import Foundation
import Photos
import UIKit
import CoreData
import Vision
import Observation
import CoreML
import ImageIO

// MARK: - Core Data Object

@objc(PhotoQuality)
public class PhotoQuality: NSManagedObject {
    @NSManaged public var localIdentifier: String
    @NSManaged public var blurScore: Double      // Laplacian variance; lower = blurrier. -1 = unknown/uncomputed.
    @NSManaged public var faceQuality: Double     // VNFaceObservation.faceCaptureQuality 0~1; -1 = no face detected.
    @NSManaged public var aestheticsScore: Double // Vision aesthetics overallScore; -1 = not computed.
    @NSManaged public var isUtility: Bool         // Vision aesthetics utility flag (receipts, documents, whiteboards).
    @NSManaged public var hasBarcode: Bool        // Qualifying QR code or barcode detected.
    @NSManaged public var isScreenshot: Bool      // System screenshot flag (skips blur/face/utility; scans barcode only).
    @NSManaged public var creationDate: Date?     // Asset creation date for newest-first sorting.
    @NSManaged public var analysisVersion: Int16  // Pipeline version for incremental backfill.
    @NSManaged public var computedAt: Date

    @nonobjc public class func fetchRequest() -> NSFetchRequest<PhotoQuality> {
        return NSFetchRequest<PhotoQuality>(entityName: "PhotoQuality")
    }
}

// MARK: - Thread-Safe Batch Processing Helpers

private nonisolated struct QualityData: Sendable {
    let localIdentifier: String
    let blurScore: Double
    let faceQuality: Double
    let aestheticsScore: Double
    let isUtility: Bool
    let hasBarcode: Bool
    let isScreenshot: Bool
    let creationDate: Date?
    let analysisVersion: Int16
}

private nonisolated struct SampledCGImage: Sendable {
    let cgImage: CGImage
    let orientation: CGImagePropertyOrientation
}

/// 一条待分析任务：按字段粒度记录是否需要重算/回填，避免重复跑已有信号
nonisolated private struct QualityWorkItem: Sendable {
    let asset: PHAsset
    let isScreenshot: Bool
    let creationDate: Date?
    let cachedBlur: Double
    let cachedFace: Double
    let cachedAesthetics: Double
    let cachedIsUtility: Bool
    let cachedHasBarcode: Bool
    let needsBlurAndFace: Bool
    let needsAesthetics: Bool
    let needsBarcode: Bool
}

// MARK: - PhotoQualityAnalyzer
//
// AI-based bad-photo detection, fully on-device (no upload, no server).
// Mirrors the architecture of PhotoSimilarityManager: programmatic Core Data
// model in its own store, incremental computation, batched background work.
//
// Signals per photo:
//   - blurScore: Laplacian variance over a small grayscale thumbnail.
//       Industry-standard sharpness measure; lower variance = blurrier.
//   - faceQuality: Vision capture quality (0~1) for the worst face in frame.
//       Covers motion blur on faces, sideways faces. -1 = no face.
//   - aestheticsScore: Vision aesthetics overallScore (0~1), computed only for
//       photos inside the Laplacian ambiguity band, where raw variance cannot
//       separate intentional bokeh / clean backgrounds from real blur. -1 =
//       not applicable.
//   - isUtility: aesthetics utility flag (screenshots, receipts, documents);
//       such photos are excluded from the blurry group.
//
// Thresholds below are empirical starting values derived from 256-long-edge
// thumbnails. They live as constants so they can be tuned without recomputing
// scores — the fetch just re-filters by the new threshold.

@MainActor
@Observable
final class PhotoQualityAnalyzer {

    // Tunable thresholds (re-evaluate against a real library before shipping).
    // Marked nonisolated: plain constants read from background analysis code.
    nonisolated static let blurBandLow: Double = 40.0     // Laplacian variance < this => definitely blurry, skip aesthetics
    nonisolated static let blurBandHigh: Double = 200.0   // Laplacian variance > this => definitely sharp, skip aesthetics
    nonisolated static let aestheticsThreshold: Double = 0.3  // in-band aesthetics overallScore < this => blurry
    nonisolated static let faceThreshold: Double = 0.3   // face capture quality < this => poor face
    nonisolated static let barcodeMinMaxSideRatio: CGFloat = 0.05 // non-screenshot non-utility barcode max side >= 5% of frame
    nonisolated static let barcodeMinAreaRatio: CGFloat = 0.0025  // or non-screenshot non-utility barcode area >= 0.25% of frame
    nonisolated static let thumbnailDimension: Int = 256  // long edge of the thumbnail used for Laplacian + face analysis
    nonisolated static let aestheticsDimension: Int = 768 // fallback long edge for aesthetics when high-res local image is unavailable
    nonisolated static let barcodeShortEdgeCap: CGFloat = 1440 // max short edge for crisp barcode decoding (preserves iPhone screenshot width)
    nonisolated static let barcodeLongEdgeCap: CGFloat = 4096  // max long edge cap to avoid OOM on ultra-tall stitched screenshots
    nonisolated static let currentAnalysisVersion: Int16 = 3 // v3: high-res local barcode sampling + DetectBarcodesRequest + relaxed threshold

    var isComputing = false
    var computingProgress: Double = 0
    var currentStep = ""

    @ObservationIgnored private var _persistentContainer: NSPersistentContainer?

    @ObservationIgnored
    private var persistentContainer: NSPersistentContainer {
        if let container = _persistentContainer { return container }
        let container = NSPersistentContainer(
            name: "PhotoQuality",
            managedObjectModel: Self.managedObjectModel
        )

        let appSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: appSupportURL, withIntermediateDirectories: true)
        let storeURL = appSupportURL.appendingPathComponent("PhotoQuality.sqlite")
        let description = NSPersistentStoreDescription(url: storeURL)
        description.setOption(true as NSNumber, forKey: NSMigratePersistentStoresAutomaticallyOption)
        description.setOption(true as NSNumber, forKey: NSInferMappingModelAutomaticallyOption)
        container.persistentStoreDescriptions = [description]

        container.loadPersistentStores { _, error in
            guard let error else { return }
            // 纯缓存库:模型迁移失败直接销毁重建,代价只是下次全量扫描重算
            print("PhotoQuality Core Data load error: \(error)")
            try? container.persistentStoreCoordinator.destroyPersistentStore(
                at: storeURL, ofType: NSSQLiteStoreType, options: nil
            )
            container.loadPersistentStores { _, retryError in
                if let retryError {
                    print("PhotoQuality Core Data reload error: \(retryError)")
                }
            }
        }
        _persistentContainer = container
        return container
    }

    @ObservationIgnored
    private var context: NSManagedObjectContext {
        persistentContainer.viewContext
    }

    var hasCachedData: Bool {
        let request = PhotoQuality.fetchRequest()
        request.fetchLimit = 1
        return (try? context.count(for: request)) ?? 0 > 0
    }

    // MARK: - Core Data Model (programmatic)

    private static let managedObjectModel: NSManagedObjectModel = {
        let model = NSManagedObjectModel()

        let entity = NSEntityDescription()
        entity.name = "PhotoQuality"
        entity.managedObjectClassName = "PhotoQuality"

        let localId = NSAttributeDescription()
        localId.name = "localIdentifier"
        localId.attributeType = .stringAttributeType
        localId.isOptional = false

        let blurAttr = NSAttributeDescription()
        blurAttr.name = "blurScore"
        blurAttr.attributeType = .doubleAttributeType
        blurAttr.isOptional = false
        blurAttr.defaultValue = -1.0

        let faceAttr = NSAttributeDescription()
        faceAttr.name = "faceQuality"
        faceAttr.attributeType = .doubleAttributeType
        faceAttr.isOptional = false
        faceAttr.defaultValue = -1.0

        let aestheticsAttr = NSAttributeDescription()
        aestheticsAttr.name = "aestheticsScore"
        aestheticsAttr.attributeType = .doubleAttributeType
        aestheticsAttr.isOptional = false
        aestheticsAttr.defaultValue = -1.0

        let utilityAttr = NSAttributeDescription()
        utilityAttr.name = "isUtility"
        utilityAttr.attributeType = .booleanAttributeType
        utilityAttr.isOptional = false
        utilityAttr.defaultValue = false

        let barcodeAttr = NSAttributeDescription()
        barcodeAttr.name = "hasBarcode"
        barcodeAttr.attributeType = .booleanAttributeType
        barcodeAttr.isOptional = false
        barcodeAttr.defaultValue = false

        let screenshotAttr = NSAttributeDescription()
        screenshotAttr.name = "isScreenshot"
        screenshotAttr.attributeType = .booleanAttributeType
        screenshotAttr.isOptional = false
        screenshotAttr.defaultValue = false

        let creationDateAttr = NSAttributeDescription()
        creationDateAttr.name = "creationDate"
        creationDateAttr.attributeType = .dateAttributeType
        creationDateAttr.isOptional = true

        let versionAttr = NSAttributeDescription()
        versionAttr.name = "analysisVersion"
        versionAttr.attributeType = .integer16AttributeType
        versionAttr.isOptional = false
        versionAttr.defaultValue = Int16(1)

        let computedAt = NSAttributeDescription()
        computedAt.name = "computedAt"
        computedAt.attributeType = .dateAttributeType
        computedAt.isOptional = false

        entity.properties = [
            localId, blurAttr, faceAttr, aestheticsAttr, utilityAttr,
            barcodeAttr, screenshotAttr, creationDateAttr, versionAttr, computedAt
        ]

        model.entities = [entity]
        return model
    }()

    // MARK: - Incremental Analysis

    func computeIfNeeded(
        assets fetchResult: PHFetchResult<PHAsset>,
        progress: (@MainActor (_ processed: Int, _ total: Int) -> Void)? = nil
    ) async {
        let cached = loadCachedState()

        var liveIdentifiers = Set<String>()
        liveIdentifiers.reserveCapacity(fetchResult.count)
        var workItems: [QualityWorkItem] = []
        fetchResult.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image else { return }
            liveIdentifiers.insert(asset.localIdentifier)
            let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)

            if let row = cached.scores[asset.localIdentifier] {
                guard row.analysisVersion < Self.currentAnalysisVersion else { return }

                if isScreenshot {
                    workItems.append(QualityWorkItem(
                        asset: asset,
                        isScreenshot: true,
                        creationDate: asset.creationDate,
                        cachedBlur: -1,
                        cachedFace: -1,
                        cachedAesthetics: -1,
                        cachedIsUtility: false,
                        cachedHasBarcode: row.hasBarcode,
                        needsBlurAndFace: false,
                        needsAesthetics: false,
                        needsBarcode: true
                    ))
                } else {
                    // 老版本缓存复用已算好的清晰度/人脸/美学，仅补齐缺失的 aesthetics(带外清晰图) 与条码检测
                    let needsBlurAndFace = row.blurScore < 0
                    let needsAesthetics = row.aestheticsScore < 0
                    workItems.append(QualityWorkItem(
                        asset: asset,
                        isScreenshot: false,
                        creationDate: asset.creationDate,
                        cachedBlur: row.blurScore,
                        cachedFace: row.faceQuality,
                        cachedAesthetics: row.aestheticsScore,
                        cachedIsUtility: row.isUtility,
                        cachedHasBarcode: row.hasBarcode,
                        needsBlurAndFace: needsBlurAndFace,
                        needsAesthetics: needsAesthetics,
                        needsBarcode: true
                    ))
                }
            } else {
                workItems.append(QualityWorkItem(
                    asset: asset,
                    isScreenshot: isScreenshot,
                    creationDate: asset.creationDate,
                    cachedBlur: -1,
                    cachedFace: -1,
                    cachedAesthetics: -1,
                    cachedIsUtility: false,
                    cachedHasBarcode: false,
                    needsBlurAndFace: !isScreenshot,
                    needsAesthetics: !isScreenshot,
                    needsBarcode: true
                ))
            }
        }

        // 清理已在系统相册中被永久删除的失效缓存行，避免重扫后数量不降
        let staleObjects = cached.objects.filter { !liveIdentifiers.contains($0.key) }.values
        if !staleObjects.isEmpty {
            for obj in staleObjects {
                context.delete(obj)
            }
            try? context.save()
        }

        guard !workItems.isEmpty else { return }

        isComputing = true
        computingProgress = 0
        currentStep = String(localized: "Analyzing photo quality...")

        let total = workItems.count
        progress?(0, total)
        // High-res barcode decode uses larger bitmaps; cap concurrency at 4 to keep memory lean.
        let maxConcurrency = min(4, max(2, ProcessInfo.processInfo.activeProcessorCount - 1))

        // Process in batches: each batch runs its photos in parallel, then
        // flushes to Core Data in one transaction back on the main actor.
        let batchSize = 50
        var allResults: [QualityData] = []
        allResults.reserveCapacity(total)

        for batchStart in stride(from: 0, to: total, by: batchSize) {
            // 用户取消分析或切入后台后立即停止后续批次，已完成批次已落盘可复用
            if Task.isCancelled { break }
            let batchEnd = min(batchStart + batchSize, total)
            let batch = Array(workItems[batchStart..<batchEnd])

            var batchResults: [QualityData] = []
            batchResults.reserveCapacity(batch.count)

            await withTaskGroup(of: QualityData.self) { group in
                var iterator = batch.makeIterator()

                // 启动初始并发任务（受 maxConcurrency 控制，避免抢占过多线程和 ANE 算力）
                for _ in 0..<maxConcurrency {
                    if let item = iterator.next() {
                        group.addTask {
                            await PhotoQualityAnalyzer.analyze(item: item)
                        }
                    }
                }

                // 每完成一个任务，存入结果并派发下一个，同时节流刷新 UI 进度
                while let result = await group.next() {
                    batchResults.append(result)

                    let currentTotal = batchStart + batchResults.count
                    let shouldUpdate = (currentTotal % 10 == 0) || (currentTotal == total) || (batchResults.count == batch.count)
                    if shouldUpdate {
                        self.computingProgress = Double(currentTotal) / Double(total)
                        self.currentStep = String(localized: "Analyzing \(currentTotal)/\(total)...")
                        progress?(currentTotal, total)
                    }

                    if !Task.isCancelled, let nextItem = iterator.next() {
                        group.addTask {
                            await PhotoQualityAnalyzer.analyze(item: nextItem)
                        }
                    }
                }
            }

            guard !Task.isCancelled else { break }
            saveQuality(batchResults, existing: cached.objects)
            allResults.append(contentsOf: batchResults)
        }

        #if DEBUG
        Self.logDistribution(allResults)
        #endif

        isComputing = false
        currentStep = ""
    }

    // MARK: - Result Groups

    func blurryGroup() -> OrganizeScanGroup? {
        let request = PhotoQuality.fetchRequest()
        // 进组两类:方差硬糊(带下界以下);模糊带内被 aesthetics 判糊且非实用图
        // 限制 blurScore <= blurBandHigh，避免清晰但美学低分的照片误入模糊分组
        request.predicate = NSPredicate(
            format: "isScreenshot == NO AND blurScore >= 0 AND (blurScore < %f OR (blurScore <= %f AND aestheticsScore >= 0 AND aestheticsScore < %f AND isUtility == NO))",
            Self.blurBandLow, Self.blurBandHigh, Self.aestheticsThreshold
        )

        let results = (try? context.fetch(request)) ?? []
        guard !results.isEmpty else { return nil }

        // Worst first: aesthetics 分数优先，缺失时用归一化方差兜底
        func rank(_ q: PhotoQuality) -> Double {
            q.aestheticsScore >= 0 ? q.aestheticsScore : min(q.blurScore / Self.blurBandHigh, 1.0)
        }
        let sorted = results.sorted { rank($0) < rank($1) }

        return OrganizeScanGroup(
            category: .blurry,
            title: String(localized: "Blurry"),
            localIdentifiers: sorted.map { $0.localIdentifier }
        )
    }

    func poorFaceGroup() -> OrganizeScanGroup? {
        let request = PhotoQuality.fetchRequest()
        request.predicate = NSPredicate(
            format: "isScreenshot == NO AND faceQuality >= 0 AND faceQuality < %f",
            Self.faceThreshold
        )

        let results = (try? context.fetch(request)) ?? []
        guard !results.isEmpty else { return nil }

        // Worst face first.
        let sorted = results.sorted { $0.faceQuality < $1.faceQuality }

        return OrganizeScanGroup(
            category: .poorFace,
            title: String(localized: "Blurry Faces"),
            localIdentifiers: sorted.map { $0.localIdentifier }
        )
    }

    func qrCodeGroup() -> OrganizeScanGroup? {
        let request = PhotoQuality.fetchRequest()
        request.predicate = NSPredicate(format: "hasBarcode == YES")
        request.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let results = (try? context.fetch(request)) ?? []
        guard !results.isEmpty else { return nil }

        return OrganizeScanGroup(
            category: .qrCodes,
            title: String(localized: "QR & Barcodes"),
            localIdentifiers: results.map { $0.localIdentifier }
        )
    }

    func documentGroup() -> OrganizeScanGroup? {
        let request = PhotoQuality.fetchRequest()
        request.predicate = NSPredicate(format: "isScreenshot == NO AND isUtility == YES")
        request.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let results = (try? context.fetch(request)) ?? []
        guard !results.isEmpty else { return nil }

        return OrganizeScanGroup(
            category: .documents,
            title: String(localized: "Documents"),
            localIdentifiers: results.map { $0.localIdentifier }
        )
    }

    // MARK: - Cache Management

    func clearCache() {
        let request = NSFetchRequest<NSFetchRequestResult>(entityName: "PhotoQuality")
        let deleteRequest = NSBatchDeleteRequest(fetchRequest: request)
        _ = try? context.execute(deleteRequest)
        try? context.save()
    }

    // MARK: - Private: Core Data Helpers

    private struct CachedRow {
        let blurScore: Double
        let faceQuality: Double
        let aestheticsScore: Double
        let isUtility: Bool
        let hasBarcode: Bool
        let analysisVersion: Int16
    }

    /// 一次取全量缓存行:scores 用于跳过/回填判定,objects 用于回填时就地更新,
    /// 避免逐行 fetch 在大库上的 O(n²) 往返
    private func loadCachedState() -> (scores: [String: CachedRow], objects: [String: PhotoQuality]) {
        let request = PhotoQuality.fetchRequest()
        let results = (try? context.fetch(request)) ?? []

        var scores: [String: CachedRow] = [:]
        scores.reserveCapacity(results.count)
        var objects: [String: PhotoQuality] = [:]
        objects.reserveCapacity(results.count)
        for row in results {
            scores[row.localIdentifier] = CachedRow(
                blurScore: row.blurScore,
                faceQuality: row.faceQuality,
                aestheticsScore: row.aestheticsScore,
                isUtility: row.isUtility,
                hasBarcode: row.hasBarcode,
                analysisVersion: row.analysisVersion
            )
            objects[row.localIdentifier] = row
        }
        return (scores, objects)
    }

    private func saveQuality(_ data: [QualityData], existing: [String: PhotoQuality]) {
        guard !data.isEmpty else { return }
        for item in data {
            // 回填任务复用已有行,全量任务新建
            let q = existing[item.localIdentifier] ?? PhotoQuality(context: context)
            q.localIdentifier = item.localIdentifier
            q.blurScore = item.blurScore
            q.faceQuality = item.faceQuality
            q.aestheticsScore = item.aestheticsScore
            q.isUtility = item.isUtility
            q.hasBarcode = item.hasBarcode
            q.isScreenshot = item.isScreenshot
            q.creationDate = item.creationDate
            q.analysisVersion = item.analysisVersion
            q.computedAt = Date()
        }
        try? context.save()
    }

    // MARK: - Analysis (background-safe)

    nonisolated private static func analyze(item: QualityWorkItem) async -> QualityData {
        let id = item.asset.localIdentifier

        func cancelledResult() -> QualityData {
            QualityData(
                localIdentifier: id,
                blurScore: -1,
                faceQuality: -1,
                aestheticsScore: -1,
                isUtility: false,
                hasBarcode: false,
                isScreenshot: item.isScreenshot,
                creationDate: item.creationDate,
                analysisVersion: currentAnalysisVersion
            )
        }

        if Task.isCancelled { return cancelledResult() }

        // 截图分支：不做清晰度/人脸/美学推理，改用高清本地采样检测条码（避免 .fastFormat 糊图漏检）
        if item.isScreenshot {
            let barcodeImage = requestBarcodeImage(for: item.asset)
                ?? requestThumbnail(for: item.asset, dimension: aestheticsDimension)
                ?? requestThumbnail(for: item.asset, dimension: thumbnailDimension)
            let hasBarcode: Bool
            if let barcodeImage {
                hasBarcode = await detectQualifyingBarcode(
                    in: barcodeImage.cgImage,
                    orientation: barcodeImage.orientation,
                    isScreenshot: true,
                    isUtility: false
                )
            } else {
                hasBarcode = false
            }
            return QualityData(
                localIdentifier: id,
                blurScore: -1,
                faceQuality: -1,
                aestheticsScore: -1,
                isUtility: false,
                hasBarcode: hasBarcode,
                isScreenshot: true,
                creationDate: item.creationDate,
                analysisVersion: currentAnalysisVersion
            )
        }

        var blur = item.cachedBlur
        var face = item.cachedFace
        var smallImage: SampledCGImage?

        if item.needsBlurAndFace {
            guard let sampled = requestThumbnail(for: item.asset, dimension: thumbnailDimension) else {
                return QualityData(
                    localIdentifier: id,
                    blurScore: -1,
                    faceQuality: -1,
                    aestheticsScore: -1,
                    isUtility: false,
                    hasBarcode: false,
                    isScreenshot: false,
                    creationDate: item.creationDate,
                    analysisVersion: currentAnalysisVersion
                )
            }
            smallImage = sampled
            blur = laplacianVariance(sampled.cgImage)
            face = faceCaptureQuality(sampled.cgImage, orientation: sampled.orientation)
        }

        guard !Task.isCancelled else { return cancelledResult() }

        var aesthetics = item.cachedAesthetics
        var isUtility = item.cachedIsUtility
        var hasBarcode = item.cachedHasBarcode

        // 仅解码一次高清图，优先保证条码识别清晰度，同时复用给全量非截图 isUtility 判定
        if item.needsAesthetics || item.needsBarcode {
            let sampledHighRes: SampledCGImage?
            if item.needsBarcode {
                sampledHighRes = requestBarcodeImage(for: item.asset)
                    ?? requestThumbnail(for: item.asset, dimension: aestheticsDimension)
                    ?? smallImage
            } else {
                sampledHighRes = requestThumbnail(for: item.asset, dimension: aestheticsDimension) ?? smallImage
            }

            if let sampledHighRes {
                if item.needsAesthetics {
                    (aesthetics, isUtility) = await aestheticsAnalysis(
                        on: sampledHighRes.cgImage,
                        orientation: sampledHighRes.orientation
                    )
                }
                if item.needsBarcode, !Task.isCancelled {
                    hasBarcode = await detectQualifyingBarcode(
                        in: sampledHighRes.cgImage,
                        orientation: sampledHighRes.orientation,
                        isScreenshot: false,
                        isUtility: isUtility
                    )
                }
            }
        }

        return QualityData(
            localIdentifier: id,
            blurScore: blur,
            faceQuality: face,
            aestheticsScore: aesthetics,
            isUtility: isUtility,
            hasBarcode: hasBarcode,
            isScreenshot: false,
            creationDate: item.creationDate,
            analysisVersion: currentAnalysisVersion
        )
    }

    /// Requests a crisp local image sized for barcode decoding (short edge <= 1440, long edge <= 4096),
    /// using .highQualityFormat (never .fastFormat degraded thumbs) and strictly no iCloud download.
    nonisolated private static func requestBarcodeImage(for asset: PHAsset) -> SampledCGImage? {
        let w = CGFloat(asset.pixelWidth)
        let h = CGFloat(asset.pixelHeight)
        let targetSize: CGSize
        if w > 0, h > 0 {
            let shortSide = min(w, h)
            let longSide = max(w, h)
            let shortScale = shortSide > barcodeShortEdgeCap ? (barcodeShortEdgeCap / shortSide) : 1.0
            let longScale = longSide > barcodeLongEdgeCap ? (barcodeLongEdgeCap / longSide) : 1.0
            let scale = min(shortScale, longScale)
            targetSize = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        } else {
            targetSize = CGSize(width: barcodeShortEdgeCap, height: barcodeShortEdgeCap)
        }
        return requestLocalImage(for: asset, targetSize: targetSize, deliveryMode: .highQualityFormat)
    }

    /// Requests a small thumbnail strictly from local storage (no iCloud download).
    nonisolated private static func requestThumbnail(for asset: PHAsset, dimension: Int) -> SampledCGImage? {
        let dim = CGFloat(dimension)
        return requestLocalImage(
            for: asset,
            targetSize: CGSize(width: dim, height: dim),
            deliveryMode: .fastFormat
        )
    }

    nonisolated private static func requestLocalImage(
        for asset: PHAsset,
        targetSize: CGSize,
        deliveryMode: PHImageRequestOptionsDeliveryMode
    ) -> SampledCGImage? {
        autoreleasepool {
            let options = PHImageRequestOptions()
            options.resizeMode = .fast
            options.deliveryMode = deliveryMode
            options.isNetworkAccessAllowed = false
            options.isSynchronous = true

            var result: SampledCGImage?
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                guard let image, let cgImage = image.cgImage else { return }
                result = SampledCGImage(
                    cgImage: cgImage,
                    orientation: cgImagePropertyOrientation(from: image.imageOrientation)
                )
            }
            return result
        }
    }

    nonisolated private static func cgImagePropertyOrientation(from uiOrientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch uiOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    /// Laplacian variance — standard image sharpness metric.
    /// Applies the kernel  0  1  0 / 1 -4 1 / 0 1 0  and returns the variance of
    /// the response. Low variance = few edges = blurry.
    nonisolated private static func laplacianVariance(_ cgImage: CGImage) -> Double {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 2, height > 2 else { return -1 }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return -1 }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let data = ctx.data else { return -1 }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height)

        var sum: Double = 0
        var sumSq: Double = 0
        var count: Int = 0

        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let idx = y * width + x
                let center = Double(pixels[idx])
                let up = Double(pixels[idx - width])
                let down = Double(pixels[idx + width])
                let left = Double(pixels[idx - 1])
                let right = Double(pixels[idx + 1])
                let lap = up + down + left + right - 4 * center
                sum += lap
                sumSq += lap * lap
                count += 1
            }
        }

        guard count > 0 else { return -1 }
        let mean = sum / Double(count)
        return sumSq / Double(count) - mean * mean
    }

    /// Worst (lowest) face capture quality among detected faces.
    /// Returns -1 when no face is found — such photos are never flagged as poor-face.
    nonisolated private static func faceCaptureQuality(_ cgImage: CGImage, orientation: CGImagePropertyOrientation) -> Double {
        let request = VNDetectFaceCaptureQualityRequest()
        #if targetEnvironment(simulator)
        if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true }; return false }) {
            request.setComputeDevice(cpu, for: .main)
        }
        #endif
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return -1
        }

        let observations = request.results ?? []
        guard !observations.isEmpty else { return -1 }

        // A group shot is only as good as its worst face.
        let qualities = observations.compactMap { $0.faceCaptureQuality }
        return Double(qualities.min() ?? -1)
    }

    /// Detects QR codes and barcodes using iOS 18 DetectBarcodesRequest (revision4).
    /// Screenshots and utility images pass at any size; regular photos require max side >= 5% or area >= 0.25%.
    nonisolated private static func detectQualifyingBarcode(
        in cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        isScreenshot: Bool,
        isUtility: Bool
    ) async -> Bool {
        var request = DetectBarcodesRequest()
        request.coalescesCompositeSymbologies = true
        #if targetEnvironment(simulator)
        if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true }; return false }) {
            request.setComputeDevice(cpu, for: .main)
        }
        #endif

        let observations: [BarcodeObservation]
        do {
            observations = try await request.perform(on: cgImage, orientation: orientation)
        } catch {
            return false
        }

        guard !observations.isEmpty else { return false }

        return observations.contains { obs in
            guard obs.payloadString != nil || obs.confidence >= 0.5 else { return false }
            if isScreenshot || isUtility { return true }
            let box = obs.boundingBox
            let maxSide = max(box.width, box.height)
            let area = box.width * box.height
            return maxSide >= barcodeMinMaxSideRatio || area >= barcodeMinAreaRatio
        }
    }

    /// Vision aesthetics (iOS 18+, new Swift API only — no legacy VN* class):
    /// overallScore plus utility detection (photos of receipts / documents / whiteboards).
    nonisolated private static func aestheticsAnalysis(
        on cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) async -> (score: Double, isUtility: Bool) {
        guard !Task.isCancelled else { return (-1, false) }

        do {
            let observation = try await CalculateImageAestheticsScoresRequest().perform(on: cgImage, orientation: orientation)
            return (Double(observation.overallScore), observation.isUtility)
        } catch {
            return (-1, false)
        }
    }

    #if DEBUG
    /// 校准辅助:全量扫描结束后打印分数分布,按真机分位点定阈值用
    nonisolated private static func logDistribution(_ data: [QualityData]) {
        guard !data.isEmpty else { return }

        func percentiles(_ values: [Double], format: String) -> String {
            guard !values.isEmpty else { return "n/a" }
            let sorted = values.sorted()
            func p(_ q: Double) -> Double {
                let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * q).rounded())))
                return sorted[idx]
            }
            return String(
                format: "p5=\(format) p25=\(format) p50=\(format) p75=\(format) p95=\(format)",
                p(0.05), p(0.25), p(0.5), p(0.75), p(0.95)
            )
        }

        let blurs = data.map(\.blurScore).filter { $0 >= 0 }
        let aesthetics = data.map(\.aestheticsScore).filter { $0 >= 0 }
        let bandCount = blurs.filter { $0 >= blurBandLow && $0 <= blurBandHigh }.count
        let utilityCount = data.filter(\.isUtility).count
        let barcodeCount = data.filter(\.hasBarcode).count

        print("PhotoQuality distribution: n=\(data.count) "
            + "blur[\(percentiles(blurs, format: "%.0f"))] "
            + "band=\(bandCount)(\(Int(Double(bandCount) / Double(max(blurs.count, 1)) * 100))%) "
            + "aesthetics n=\(aesthetics.count) [\(percentiles(aesthetics, format: "%.3f"))] "
            + "utility=\(utilityCount) barcode=\(barcodeCount)")
    }
    #endif
}
