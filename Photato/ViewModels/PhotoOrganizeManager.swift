import Foundation
import Photos
import UIKit

@MainActor
@Observable
final class PhotoOrganizeManager {
    var isAnalyzing: Bool = false
    var analysisProgress: Double = 0
    var currentStep: String = ""
    var scanResults: [OrganizeCategory: [OrganizeScanGroup]] = [:]
    var categoryStats: [OrganizeCategory: Int] = [:]
    var categoryTotalSizes: [OrganizeCategory: Int64] = [:]
    var totalPhotoCount: Int = 0
    var categoryPageStates: [OrganizeCategory: OrganizeCategoryPageState] = [:]
    var hasLoadedInitialData = false
    var hasCompletedFullScan = false
    var isQuickAnalyzing: Bool = false
    var completedCategories: Set<OrganizeCategory> = []

    let similarityManager = PhotoSimilarityManager()
    let qualityAnalyzer = PhotoQualityAnalyzer()

    private var analysisTask: Task<Void, Never>?
    private var activeStaging: StagedScanBuffer?

    private struct StagedScanBuffer {
        var results: [OrganizeCategory: [OrganizeScanGroup]] = [:]
        var stats: [OrganizeCategory: Int] = [:]
        var totalSizes: [OrganizeCategory: Int64] = [:]
    }
    @ObservationIgnored
    private nonisolated(unsafe) var backgroundObserver: NSObjectProtocol?

    init() {
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isAnalyzing else { return }
                self.cancelAnalysis()
            }
        }
    }

    deinit {
        if let observer = backgroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var totalGroupCount: Int {
        scanResults.values.reduce(0) { $0 + $1.count }
    }

    func stat(for category: OrganizeCategory) -> Int {
        categoryStats[category] ?? 0
    }

    func totalSize(for category: OrganizeCategory) -> Int64? {
        categoryTotalSizes[category]
    }

    /// 提取指定分类前 N 张代表性照片的 localIdentifier，用于首页英雄卡片拼贴预览
    func previewIdentifiers(
        for category: OrganizeCategory,
        excluding excludedIDs: Set<String> = [],
        limit: Int = 3
    ) -> [String] {
        guard limit > 0, let groups = scanResults[category], !groups.isEmpty else { return [] }
        let requiresGroupPair = (category == .similar || category == .duplicates)

        var selected: [String] = []
        var seen = Set<String>()
        for group in groups {
            let activeIDs = excludedIDs.isEmpty
                ? group.localIdentifiers
                : group.localIdentifiers.filter { !excludedIDs.contains($0) }
            if requiresGroupPair && activeIDs.count < 2 { continue }

            // 重复照片仅取第一组内的 2~3 张，保证拼贴直观体现重复效果
            if category == .duplicates {
                return Array(activeIDs.prefix(limit))
            }

            for id in activeIDs where seen.insert(id).inserted {
                selected.append(id)
                if selected.count >= limit { return selected }
            }
        }
        return selected
    }

    /// 功能类型：清理功能分类，计入可清理照片统计（与清理页口径一致）
    static let functionCategories: [OrganizeCategory] = [
        .similar,
        .duplicates,
        .largeFiles,
        .largeVideos,
        .screenRecordings,
        .blurry,
        .poorFace,
        .lowQuality
    ]

    /// 内容分类 / 实用工具：单独归档展示，不计入可清理照片（junkCount）统计
    static let utilityCategories: [OrganizeCategory] = [
        .qrCodes,
        .documents,
        .screenshots
    ]

    /// 需要全量深度扫描后才展示结果的分类（.screenshots 由 quickAnalysis 元数据快扫即出，不阻塞）
    static let fullScanCategories: Set<OrganizeCategory> = Set(functionCategories + [.qrCodes, .documents])

    var videoSortOrders: [OrganizeCategory: VideoSortOrder] = [:]

    func videoSortOrder(for category: OrganizeCategory) -> VideoSortOrder {
        videoSortOrders[category] ?? .size
    }

    /// 可清理照片总数：功能分类去重后的唯一照片数
    var cleanablePhotoCount: Int {
        uniqueJunkCount(categories: Self.functionCategories)
    }

    /// 可清理照片数量：给定功能分类下去重后的唯一照片数。
    /// 分类之间互相重叠（如重复组几乎必然也在相似组里，一张模糊截图同时
    /// 计入截图与模糊），简单求和会重复计数导致可清理照片数大于照片总数，
    /// 因此按 localIdentifier 取并集口径
    func uniqueJunkCount(categories: [OrganizeCategory]) -> Int {
        var ids = Set<String>()
        for category in categories {
            ids.formUnion(identifiers(for: category))
        }
        return ids.count
    }

    // MARK: - Fetch System Photos (returns raw PHFetchResult, no wrapping)

    private func fetchSystemPHAssets() -> PHFetchResult<PHAsset> {
        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.predicate = NSPredicate(format: "mediaType IN %@", [
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        ])
        fetchOptions.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared]
        fetchOptions.includeAllBurstAssets = false
        return PHAsset.fetchAssets(with: fetchOptions)
    }

    // MARK: - Quick Analysis

    func quickAnalysis() async {
        guard !isAnalyzing && !isQuickAnalyzing else { return }
        isQuickAnalyzing = true
        defer {
            isQuickAnalyzing = false
            hasLoadedInitialData = true
        }

        // 1. Try instant JSON cache load (no Core Data, no computation)
        if loadCacheSummary() {
            let missingSizeCategories = OrganizeCategory.allCases.filter {
                stat(for: $0) > 0 && categoryTotalSizes[$0] == nil
            }
            if !missingSizeCategories.isEmpty {
                await updateCategoryTotalSizes(for: missingSizeCategories)
                saveCacheSummary(totalPhotoCount: totalPhotoCount, isFullScan: hasCompletedFullScan)
            }
            return
        }

        // 2. No JSON cache — fall back to Core Data path
        let hasCache = similarityManager.hasCachedData

        if hasCache {
            if let lg = similarityManager.largeFileGroup() {
                scanResults[.largeFiles] = [lg]
                categoryStats[.largeFiles] = lg.localIdentifiers.count
            }
            if let lv = similarityManager.largeVideoGroup() {
                scanResults[.largeVideos] = [lv]
                categoryStats[.largeVideos] = lv.localIdentifiers.count
            }
            if let lq = similarityManager.lowQualityGroup() {
                scanResults[.lowQuality] = [lq]
                categoryStats[.lowQuality] = lq.localIdentifiers.count
            }
            let (similar, duplicates) = await similarityManager.similarAndDuplicateGroups(skipValidation: true)
            if !similar.isEmpty {
                scanResults[.similar] = similar
                categoryStats[.similar] = similar.reduce(0) { $0 + $1.localIdentifiers.count }
            }
            if !duplicates.isEmpty {
                scanResults[.duplicates] = duplicates
                categoryStats[.duplicates] = duplicates.reduce(0) { $0 + $1.localIdentifiers.count }
            }
        }
        if qualityAnalyzer.hasCachedData {
            applyQualityGroups()
        }

        let fetchResult = fetchSystemPHAssets()
        totalPhotoCount = fetchResult.count
        await scanMetadataCategories(from: fetchResult)

        let missingSizeCategories = OrganizeCategory.allCases.filter {
            stat(for: $0) > 0 && categoryTotalSizes[$0] == nil
        }
        if !missingSizeCategories.isEmpty {
            await updateCategoryTotalSizes(for: missingSizeCategories)
        }

        // Save cache for next launch
        if totalGroupCount > 0 {
            saveCacheSummary(totalPhotoCount: totalPhotoCount)
        }
    }

    // MARK: - JSON Cache

    private var cacheFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(OrganizeCacheSummary.fileName)
    }

    @discardableResult
    private func loadCacheSummary() -> Bool {
        guard FileManager.default.fileExists(atPath: cacheFileURL.path) else {
            return false
        }

        do {
            let data = try Data(contentsOf: cacheFileURL)
            let summary = try JSONDecoder().decode(OrganizeCacheSummary.self, from: data)

            guard summary.version == OrganizeCacheSummary.currentVersion else {
                try? FileManager.default.removeItem(at: cacheFileURL)
                return false
            }

            loadFlatCategoryFromCache(.screenshots, ids: summary.screenshotIds)
            loadFlatCategoryFromCache(.largeFiles, ids: summary.largeFileIds, potentialSpaceSaved: summary.largeFileTotalSize)
            loadFlatCategoryFromCache(.largeVideos, ids: summary.largeVideoIds, potentialSpaceSaved: summary.largeVideoTotalSize)
            loadFlatCategoryFromCache(.screenRecordings, ids: summary.screenRecordingIds, potentialSpaceSaved: summary.screenRecordingTotalSize)
            loadFlatCategoryFromCache(.lowQuality, ids: summary.lowQualityIds)

            if !summary.similarGroups.isEmpty {
                let loaded = summary.similarGroups.map { item in
                    OrganizeScanGroup(
                        category: .similar,
                        title: String(localized: "\(item.localIdentifiers.count) similar"),
                        localIdentifiers: item.localIdentifiers,
                        sampleDate: item.sampleDate
                    )
                }
                scanResults[.similar] = loaded.sorted { ($0.sampleDate ?? .distantPast) > ($1.sampleDate ?? .distantPast) }
                categoryStats[.similar] = loaded.reduce(0) { $0 + $1.localIdentifiers.count }
            }

            if !summary.duplicateGroups.isEmpty {
                let loaded = summary.duplicateGroups.map { item in
                    OrganizeScanGroup(
                        category: .duplicates,
                        title: String(localized: "\(item.localIdentifiers.count) duplicates"),
                        localIdentifiers: item.localIdentifiers,
                        sampleDate: item.sampleDate
                    )
                }
                scanResults[.duplicates] = loaded.sorted { ($0.sampleDate ?? .distantPast) > ($1.sampleDate ?? .distantPast) }
                categoryStats[.duplicates] = loaded.reduce(0) { $0 + $1.localIdentifiers.count }
            }

            loadFlatCategoryFromCache(.blurry, ids: summary.blurryIds)
            loadFlatCategoryFromCache(.poorFace, ids: summary.poorFaceIds)
            loadFlatCategoryFromCache(.qrCodes, ids: summary.qrCodeIds)
            loadFlatCategoryFromCache(.documents, ids: summary.documentIds)

            categoryTotalSizes.removeAll()
            if let cachedSizes = summary.categorySizes {
                for (rawValue, size) in cachedSizes {
                    if let category = OrganizeCategory(rawValue: rawValue), size >= 0 {
                        categoryTotalSizes[category] = size
                    }
                }
            }
            if summary.largeFileTotalSize > 0 { categoryTotalSizes[.largeFiles] = summary.largeFileTotalSize }
            if summary.largeVideoTotalSize > 0 { categoryTotalSizes[.largeVideos] = summary.largeVideoTotalSize }
            if summary.screenRecordingTotalSize > 0 { categoryTotalSizes[.screenRecordings] = summary.screenRecordingTotalSize }

            totalPhotoCount = summary.totalPhotoCount
            hasCompletedFullScan = summary.hasCompletedFullScan ?? false
            return true
        } catch {
            try? FileManager.default.removeItem(at: cacheFileURL)
            hasCompletedFullScan = false
            return false
        }
    }

    private func saveCacheSummary(totalPhotoCount: Int, isFullScan: Bool = false) {
        let screenshotIds = identifiers(for: .screenshots)
        let largeFileIds = identifiers(for: .largeFiles)
        let largeFileTotalSize = scanResults[.largeFiles]?.first?.potentialSpaceSaved ?? 0
        let largeVideoIds = identifiers(for: .largeVideos)
        let largeVideoTotalSize = scanResults[.largeVideos]?.first?.potentialSpaceSaved ?? 0
        let screenRecordingIds = identifiers(for: .screenRecordings)
        let screenRecordingTotalSize = scanResults[.screenRecordings]?.first?.potentialSpaceSaved ?? 0
        let lowQualityIds = identifiers(for: .lowQuality)
        let blurryIds = identifiers(for: .blurry)
        let poorFaceIds = identifiers(for: .poorFace)
        let qrCodeIds = identifiers(for: .qrCodes)
        let documentIds = identifiers(for: .documents)
        let similarGroups = scanResults[.similar]?.map {
            OrganizeCacheGroupItem(localIdentifiers: $0.localIdentifiers, sampleDate: $0.sampleDate)
        } ?? []
        let duplicateGroups = scanResults[.duplicates]?.map {
            OrganizeCacheGroupItem(localIdentifiers: $0.localIdentifiers, sampleDate: $0.sampleDate)
        } ?? []

        let encodedCategorySizes = Dictionary(
            uniqueKeysWithValues: categoryTotalSizes.map { ($0.key.rawValue, $0.value) }
        )

        let summary = OrganizeCacheSummary(
            version: OrganizeCacheSummary.currentVersion,
            timestamp: Date(),
            totalPhotoCount: totalPhotoCount,
            screenshotIds: screenshotIds,
            largeFileIds: largeFileIds,
            largeFileTotalSize: largeFileTotalSize,
            largeVideoIds: largeVideoIds,
            largeVideoTotalSize: largeVideoTotalSize,
            screenRecordingIds: screenRecordingIds,
            screenRecordingTotalSize: screenRecordingTotalSize,
            lowQualityIds: lowQualityIds,
            similarGroups: similarGroups,
            duplicateGroups: duplicateGroups,
            blurryIds: blurryIds,
            poorFaceIds: poorFaceIds,
            qrCodeIds: qrCodeIds,
            documentIds: documentIds,
            hasCompletedFullScan: isFullScan,
            categorySizes: encodedCategorySizes
        )

        do {
            let data = try JSONEncoder().encode(summary)
            try data.write(to: cacheFileURL, options: .atomic)
        } catch {
            print("Failed to save organize cache: \(error)")
        }
    }

    // MARK: - Full Analysis

    func startFullAnalysis() {
        cancelAnalysis()

        analysisTask = Task {
            let isRescan = hasCompletedFullScan
            isAnalyzing = true
            analysisProgress = 0
            currentStep = ""
            completedCategories.removeAll()

            if isRescan {
                activeStaging = StagedScanBuffer()
            } else {
                activeStaging = nil
                scanResults.removeAll()
                categoryStats.removeAll()
                categoryTotalSizes.removeAll()
                categoryPageStates.removeAll()
            }

            let fetchResult = fetchSystemPHAssets()
            totalPhotoCount = fetchResult.count

            guard totalPhotoCount > 0 else {
                if isRescan {
                    activeStaging = nil
                    scanResults.removeAll()
                    categoryStats.removeAll()
                    categoryTotalSizes.removeAll()
                    categoryPageStates.removeAll()
                }
                isAnalyzing = false
                return
            }

            let totalSteps: Double = 7
            videoSortOrders.removeAll()

            currentStep = String(localized: "Scanning for metadata...")
            await scanMetadataCategories(from: fetchResult)
            completedCategories.insert(.screenshots)
            analysisProgress = 1.0 / totalSteps

            guard !Task.isCancelled else { return }

            currentStep = String(localized: "Scanning for large files...")
            await scanLargeFiles(from: fetchResult, startProgress: 1.0 / totalSteps, endProgress: 2.0 / totalSteps)
            completedCategories.insert(.largeFiles)
            analysisProgress = 2.0 / totalSteps

            guard !Task.isCancelled else { return }

            currentStep = String(localized: "Scanning for large videos...")
            await scanVideos(from: fetchResult, startProgress: 2.0 / totalSteps, endProgress: 3.0 / totalSteps)
            completedCategories.formUnion([.largeVideos, .screenRecordings])
            analysisProgress = 3.0 / totalSteps

            guard !Task.isCancelled else { return }

            currentStep = String(localized: "Scanning for low quality...")
            await scanLowQuality(from: fetchResult, startProgress: 3.0 / totalSteps, endProgress: 4.0 / totalSteps)
            completedCategories.insert(.lowQuality)
            analysisProgress = 4.0 / totalSteps

            guard !Task.isCancelled else { return }

            currentStep = String(localized: "Scanning for similar photos...")
            await similarityManager.computeIfNeeded(assets: fetchResult)
            analysisProgress = 5.0 / totalSteps

            let (similar, duplicates) = await similarityManager.similarAndDuplicateGroups()
            commitGroups(.similar, groups: similar)
            commitGroups(.duplicates, groups: duplicates)
            await updateCategoryTotalSizes(for: [.similar, .duplicates])
            completedCategories.formUnion([.similar, .duplicates])

            guard !Task.isCancelled else { return }

            currentStep = String(localized: "Analyzing photo quality...")
            let qualityStartProgress = 5.0 / totalSteps
            await qualityAnalyzer.computeIfNeeded(assets: fetchResult) { processed, total in
                let fraction = Double(processed) / Double(max(total, 1))
                let current = qualityStartProgress + (1.0 - qualityStartProgress) * fraction
                if abs(current - self.analysisProgress) >= 0.01 || processed == total {
                    self.analysisProgress = current
                }
            }
            guard !Task.isCancelled else { return }

            applyQualityGroups()
            await updateCategoryTotalSizes(for: [.blurry, .poorFace, .qrCodes, .documents])
            completedCategories.formUnion([.blurry, .poorFace, .qrCodes, .documents])

            if let staged = activeStaging {
                scanResults = staged.results
                categoryStats = staged.stats
                categoryTotalSizes = staged.totalSizes
                activeStaging = nil
                categoryPageStates.removeAll()
            }

            analysisProgress = 1.0
            currentStep = ""
            saveCacheSummary(totalPhotoCount: totalPhotoCount, isFullScan: true)
            hasCompletedFullScan = true
            isAnalyzing = false
        }
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        activeStaging = nil
        isAnalyzing = false
        analysisProgress = 0
        currentStep = ""
        completedCategories.removeAll()
    }

    // MARK: - Scan: Metadata Categories (single pass)

    private func scanMetadataCategories(from fetchResult: PHFetchResult<PHAsset>) async {
        let screenshots: [PHAsset] = await Task.detached(priority: .userInitiated) {
            var assets: [PHAsset] = []
            fetchResult.enumerateObjects { asset, _, _ in
                if asset.mediaSubtypes.contains(.photoScreenshot) {
                    assets.append(asset)
                }
            }
            return assets
        }.value

        let sizes = await similarityManager.getOrFetchFileSizes(for: screenshots)
        let totalSize = screenshots.reduce(Int64(0)) { $0 + (sizes[$1.localIdentifier] ?? 0) }
        storeFlatCategory(.screenshots, identifiers: screenshots.map(\.localIdentifier), potentialSpaceSaved: totalSize)
    }

    // MARK: - Shared Helpers

    /// 从 PhotoQualityAnalyzer 读取四个质量/实用图分组并写入统计与结果字典
    private func applyQualityGroups() {
        let groups: [(OrganizeCategory, OrganizeScanGroup?)] = [
            (.blurry, qualityAnalyzer.blurryGroup()),
            (.poorFace, qualityAnalyzer.poorFaceGroup()),
            (.qrCodes, qualityAnalyzer.qrCodeGroup()),
            (.documents, qualityAnalyzer.documentGroup())
        ]
        for (category, group) in groups {
            commitGroups(category, groups: group.map { [$0] } ?? [])
        }
    }

    private func commitGroups(_ category: OrganizeCategory, groups: [OrganizeScanGroup]) {
        let count = groups.reduce(0) { $0 + $1.localIdentifiers.count }
        if activeStaging != nil {
            if groups.isEmpty {
                activeStaging?.results.removeValue(forKey: category)
                activeStaging?.totalSizes[category] = 0
            } else {
                activeStaging?.results[category] = groups
            }
            activeStaging?.stats[category] = count
        } else {
            if groups.isEmpty {
                scanResults.removeValue(forKey: category)
                categoryTotalSizes[category] = 0
            } else {
                scanResults[category] = groups
            }
            categoryStats[category] = count
        }
    }

    private func storeFlatCategory(_ category: OrganizeCategory, identifiers: [String], potentialSpaceSaved: Int64 = 0) {
        let groups: [OrganizeScanGroup] = identifiers.isEmpty ? [] : [
            OrganizeScanGroup(
                category: category,
                title: category.localizedText,
                localIdentifiers: identifiers,
                potentialSpaceSaved: potentialSpaceSaved
            )
        ]
        commitGroups(category, groups: groups)

        if potentialSpaceSaved > 0 || identifiers.isEmpty {
            if activeStaging != nil {
                activeStaging?.totalSizes[category] = potentialSpaceSaved
            } else {
                categoryTotalSizes[category] = potentialSpaceSaved
            }
            if potentialSpaceSaved > 0 {
                SizeCache.save(category.rawValue, size: potentialSpaceSaved)
            }
        }
    }

    private func loadFlatCategoryFromCache(_ category: OrganizeCategory, ids: [String], potentialSpaceSaved: Int64 = 0) {
        guard !ids.isEmpty else { return }
        scanResults[category] = [OrganizeScanGroup(
            category: category,
            title: category.localizedText,
            localIdentifiers: ids,
            potentialSpaceSaved: potentialSpaceSaved
        )]
        categoryStats[category] = ids.count
        if potentialSpaceSaved > 0 {
            categoryTotalSizes[category] = potentialSpaceSaved
        }
    }

    /// 批量计算并记录指定分类的总体积（复用 PhotoFingerprint/PHAssetSizeHelper 缓存）
    private func updateCategoryTotalSizes(for categories: [OrganizeCategory]) async {
        var remaining: [OrganizeCategory] = []

        func currentIdentifiers(for category: OrganizeCategory) -> [String] {
            if let staged = activeStaging {
                return staged.results[category]?.flatMap { $0.localIdentifiers } ?? []
            }
            return identifiers(for: category)
        }

        func setTotalSize(_ total: Int64, for category: OrganizeCategory) {
            if activeStaging != nil {
                activeStaging?.totalSizes[category] = total
            } else {
                categoryTotalSizes[category] = total
            }
            if total > 0 {
                SizeCache.save(category.rawValue, size: total)
            }
        }

        for category in categories {
            let precomputed = (activeStaging?.results[category] ?? scanResults[category])?.first?.potentialSpaceSaved ?? 0
            if precomputed > 0 {
                setTotalSize(precomputed, for: category)
                continue
            }

            let ids = currentIdentifiers(for: category)
            if ids.isEmpty {
                setTotalSize(0, for: category)
            } else {
                remaining.append(category)
            }
        }

        guard !remaining.isEmpty else { return }

        var allUniqueIDs = Set<String>()
        for category in remaining {
            allUniqueIDs.formUnion(currentIdentifiers(for: category))
        }

        let assets: [PHAsset] = await Task.detached(priority: .userInitiated) {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: Array(allUniqueIDs), options: nil)
            var list: [PHAsset] = []
            list.reserveCapacity(fetchResult.count)
            fetchResult.enumerateObjects { asset, _, _ in
                list.append(asset)
            }
            return list
        }.value

        let sizes = await similarityManager.getOrFetchFileSizes(for: assets)

        for category in remaining {
            let uniqueIDs = Set(currentIdentifiers(for: category))
            let total = uniqueIDs.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
            setTotalSize(total, for: category)
        }
    }

    private func identifiers(for category: OrganizeCategory) -> [String] {
        scanResults[category]?.flatMap { $0.localIdentifiers } ?? []
    }

    // MARK: - Scan: Large Photos (Option A: >= 10MB, or >= 24MP & >= 6MB)

    static let minLargeFileSize: Int64 = 10 * 1024 * 1024       // 10MB 绝对门槛
    static let highResThreshold: Int = 6000 * 4000              // 2400 万像素 (如 iPhone 24MP/48MP/全景)
    static let highResMinSize: Int64 = 6 * 1024 * 1024          // 6MB (高像素下的体积门槛)

    // MARK: - Scan: Large Videos (>= 50MB or >= 60s) & Screen Recordings

    nonisolated static let minLargeVideoSize: Int64 = 50 * 1024 * 1024      // 50MB 体积门槛
    nonisolated static let minLargeVideoDuration: Double = 60.0             // 60 秒时长门槛

    private func fetchSizesWithProgress(
        for assets: [PHAsset],
        startProgress: Double,
        endProgress: Double
    ) async -> [String: Int64] {
        let progressStep = (endProgress - startProgress) / 50
        return await similarityManager.getOrFetchFileSizes(for: assets) { processed, total in
            let current = startProgress + (endProgress - startProgress) * Double(processed) / Double(max(total, 1))
            if abs(current - self.analysisProgress) >= progressStep || processed == total {
                self.analysisProgress = current
            }
        }
    }

    private func scanLargeFiles(from fetchResult: PHFetchResult<PHAsset>, startProgress: Double, endProgress: Double) async {
        // 收集所有静态图片资产（枚举移出主线程，与 scanMetadataCategories 一致）
        let candidates: [(identifier: String, asset: PHAsset, resolution: Int)] = await Task.detached(priority: .userInitiated) {
            var list: [(identifier: String, asset: PHAsset, resolution: Int)] = []
            fetchResult.enumerateObjects { asset, _, _ in
                guard asset.mediaType == .image else { return }
                list.append((asset.localIdentifier, asset, asset.pixelWidth * asset.pixelHeight))
            }
            return list
        }.value

        let sizes = await fetchSizesWithProgress(
            for: candidates.map(\.asset),
            startProgress: startProgress,
            endProgress: endProgress
        )

        var sized: [(identifier: String, size: Int64)] = []
        for candidate in candidates {
            guard let size = sizes[candidate.identifier] else { continue }
            // 判定条件：真实大小 >= 10MB，或者超高分辨率(>=24MP)且大小 >= 6MB
            if size >= Self.minLargeFileSize || (candidate.resolution >= Self.highResThreshold && size >= Self.highResMinSize) {
                sized.append((candidate.identifier, size))
            }
        }

        let sorted = sized.sorted { $0.size > $1.size }
        let totalSize = sorted.reduce(Int64(0)) { $0 + $1.size }
        storeFlatCategory(.largeFiles, identifiers: sorted.map(\.identifier), potentialSpaceSaved: totalSize)
    }

    private func scanVideos(from fetchResult: PHFetchResult<PHAsset>, startProgress: Double, endProgress: Double) async {
        let videoAssets: [PHAsset] = await Task.detached(priority: .userInitiated) {
            var list: [PHAsset] = []
            fetchResult.enumerateObjects { asset, _, _ in
                guard asset.mediaType == .video else { return }
                list.append(asset)
            }
            return list
        }.value

        let sizes = await fetchSizesWithProgress(
            for: videoAssets,
            startProgress: startProgress,
            endProgress: endProgress
        )

        let (largeVideoIds, largeVideoTotalSize, screenRecordingIds, screenRecordingTotalSize) =
            await Task.detached(priority: .userInitiated) {
                var largeVideos: [(id: String, size: Int64, duration: Double)] = []
                var screenRecordings: [(id: String, size: Int64, duration: Double)] = []

                for asset in videoAssets {
                    let id = asset.localIdentifier
                    let size = sizes[id] ?? 0
                    let duration = asset.duration

                    if size >= Self.minLargeVideoSize || duration >= Self.minLargeVideoDuration {
                        largeVideos.append((id, size, duration))
                    }

                    if Self.isScreenRecording(asset) {
                        screenRecordings.append((id, size, duration))
                    }
                }

                let sortedLarge = largeVideos.sorted {
                    if $0.size != $1.size { return $0.size > $1.size }
                    return $0.duration > $1.duration
                }
                let largeTotal = sortedLarge.reduce(Int64(0)) { $0 + $1.size }

                let sortedRecordings = screenRecordings.sorted {
                    if $0.size != $1.size { return $0.size > $1.size }
                    return $0.duration > $1.duration
                }
                let recordingTotal = sortedRecordings.reduce(Int64(0)) { $0 + $1.size }

                return (sortedLarge.map(\.id), largeTotal, sortedRecordings.map(\.id), recordingTotal)
            }.value

        storeFlatCategory(.largeVideos, identifiers: largeVideoIds, potentialSpaceSaved: largeVideoTotalSize)
        storeFlatCategory(.screenRecordings, identifiers: screenRecordingIds, potentialSpaceSaved: screenRecordingTotalSize)
    }

    nonisolated private static func isScreenRecording(_ asset: PHAsset) -> Bool {
        let resources = PHAssetResource.assetResources(for: asset)
        return resources.contains { resource in
            let name = resource.originalFilename.lowercased()
            return name.hasPrefix("rpreplay")
                || name.hasPrefix("screenrecording")
                || name.hasPrefix("screen_recording")
        }
    }

    /// 切换视频分类（「超大视频」「屏幕录制」）排序维度（按文件大小 / 按视频时长 / 按拍摄日期）并重建分页首屏
    func resortVideos(for category: OrganizeCategory, by sortOrder: VideoSortOrder) async {
        videoSortOrders[category] = sortOrder
        let currentIds = categoryPageStates[category]?.allIdentifiers ?? identifiers(for: category)
        guard !currentIds.isEmpty else { return }

        var loadingState = categoryPageStates[category] ?? OrganizeCategoryPageState()
        loadingState.allIdentifiers = currentIds
        loadingState.loadedPhotos = []
        loadingState.currentPage = 0
        loadingState.hasMore = true
        loadingState.isLoading = true
        categoryPageStates[category] = loadingState

        let assets: [PHAsset] = await Task.detached(priority: .userInitiated) {
            let result = PHAsset.fetchAssets(withLocalIdentifiers: currentIds, options: nil)
            var list: [PHAsset] = []
            list.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in
                list.append(asset)
            }
            return list
        }.value

        let sizes: [String: Int64]
        if sortOrder == .size {
            sizes = await similarityManager.getOrFetchFileSizes(for: assets)
        } else {
            sizes = [:]
        }

        let sortedIds = await Task.detached(priority: .userInitiated) {
            assets.sorted { lhs, rhs in
                switch sortOrder {
                case .size:
                    let ls = sizes[lhs.localIdentifier] ?? PHAssetSizeHelper.getCachedSize(for: lhs) ?? 0
                    let rs = sizes[rhs.localIdentifier] ?? PHAssetSizeHelper.getCachedSize(for: rhs) ?? 0
                    if ls != rs { return ls > rs }
                    return lhs.duration > rhs.duration
                case .duration:
                    if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
                    let ls = PHAssetSizeHelper.getCachedSize(for: lhs) ?? 0
                    let rs = PHAssetSizeHelper.getCachedSize(for: rhs) ?? 0
                    return ls > rs
                case .date:
                    let ld = lhs.creationDate ?? lhs.modificationDate ?? .distantPast
                    let rd = rhs.creationDate ?? rhs.modificationDate ?? .distantPast
                    if ld != rd { return ld > rd }
                    let ls = PHAssetSizeHelper.getCachedSize(for: lhs) ?? 0
                    let rs = PHAssetSizeHelper.getCachedSize(for: rhs) ?? 0
                    return ls > rs
                }
            }.map(\.localIdentifier)
        }.value

        var state = OrganizeCategoryPageState()
        state.allIdentifiers = sortedIds
        state.hasMore = !sortedIds.isEmpty
        state.isLoading = false
        categoryPageStates[category] = state

        if state.hasMore {
            await loadMorePhotos(for: category)
        }
    }

    // MARK: - Scan: Low Quality (two-pass: metadata filter → size check)

    private func scanLowQuality(from fetchResult: PHFetchResult<PHAsset>, startProgress: Double, endProgress: Double) async {
        let minResolution = 1920 * 1080
        let maxFileSize: Int64 = 50 * 1024

        // Pass 1: low-res candidates（枚举移出主线程）
        let candidates: [(identifier: String, asset: PHAsset, resolution: Int)] = await Task.detached(priority: .userInitiated) {
            var list: [(identifier: String, asset: PHAsset, resolution: Int)] = []
            fetchResult.enumerateObjects { asset, _, _ in
                guard asset.mediaType == .image else { return }
                let resolution = asset.pixelWidth * asset.pixelHeight
                if resolution < minResolution {
                    list.append((asset.localIdentifier, asset, resolution))
                }
            }
            return list
        }.value

        // Pass 2: 批量获取大小后过滤（替代逐张 N+1）
        let sizes = await fetchSizesWithProgress(
            for: candidates.map(\.asset),
            startProgress: startProgress,
            endProgress: endProgress
        )

        var lowQuality: [(identifier: String, resolution: Int)] = []
        var lowQualityTotalSize: Int64 = 0
        for candidate in candidates {
            guard let size = sizes[candidate.identifier] else { continue }
            if size <= maxFileSize {
                lowQuality.append((candidate.identifier, candidate.resolution))
                lowQualityTotalSize += size
            }
        }

        let sorted = lowQuality.sorted { $0.resolution < $1.resolution }
        storeFlatCategory(.lowQuality, identifiers: sorted.map(\.identifier), potentialSpaceSaved: lowQualityTotalSize)
    }

    // MARK: - Paginated Category Loading

    func isCategoryLoaded(_ category: OrganizeCategory) -> Bool {
        guard let state = categoryPageStates[category] else { return false }
        if state.isLoading { return true }
        if category == .similar || category == .duplicates {
            return !state.groups.isEmpty || !state.hasMore
        } else {
            return !state.loadedPhotos.isEmpty || !state.hasMore
        }
    }

    func loadCategory(_ category: OrganizeCategory) async {
        guard !isCategoryLoaded(category) else { return }

        var state = OrganizeCategoryPageState()
        let groups = scanResults[category] ?? []
        state.allIdentifiers = identifiers(for: category)

        if category == .similar || category == .duplicates {
            state.hasMore = !groups.isEmpty
            categoryPageStates[category] = state
            if state.hasMore {
                await loadMoreGroups(for: category)
            }
        } else if category == .largeVideos || category == .screenRecordings {
            state.hasMore = !state.allIdentifiers.isEmpty
            categoryPageStates[category] = state
            if state.hasMore {
                await resortVideos(for: category, by: videoSortOrder(for: category))
            }
        } else {
            state.hasMore = !state.allIdentifiers.isEmpty
            categoryPageStates[category] = state
            if state.hasMore {
                await loadMorePhotos(for: category)
            }
        }
    }

    // MARK: - Grouped Loading (similar/duplicates 分批按需加载)

    func loadMoreGroups(for category: OrganizeCategory) async {
        guard var state = categoryPageStates[category],
              state.hasMore,
              !state.isLoading else { return }

        state.isLoading = true
        categoryPageStates[category] = state

        let scanGroups = scanResults[category] ?? []
        let startIndex = state.groups.count
        let endIndex = min(startIndex + OrganizeCategoryPageState.groupBatchSize, scanGroups.count)

        guard startIndex < scanGroups.count else {
            state.hasMore = false
            state.isLoading = false
            categoryPageStates[category] = state
            return
        }

        let groupsToLoad = Array(scanGroups[startIndex..<endIndex])
        let batchIdentifiers = groupsToLoad.flatMap { $0.localIdentifiers }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: batchIdentifiers, options: nil)
        var assetMap: [String: PHAsset] = [:]
        fetchResult.enumerateObjects { asset, _, _ in
            assetMap[asset.localIdentifier] = asset
        }

        var newGroups: [OrganizeGroupDisplay] = []
        var newPhotos: [PhotoAsset] = []

        for scanGroup in groupsToLoad {
            var displayGroup = OrganizeGroupDisplay(
                id: scanGroup.id,
                title: scanGroup.title,
                localIdentifiers: scanGroup.localIdentifiers,
                sampleDate: scanGroup.sampleDate
            )

            for identifier in scanGroup.localIdentifiers {
                if let asset = assetMap[identifier] {
                    let photoAsset = PhotoAsset(asset: asset)
                    displayGroup.loadedPhotos.append(photoAsset)
                    newPhotos.append(photoAsset)
                }
            }

            if let best = displayGroup.loadedPhotos.max(by: {
                Self.evaluateBestPhotoScore(for: $0) < Self.evaluateBestPhotoScore(for: $1)
            }) {
                displayGroup.bestPhotoId = best.id
            }

            newGroups.append(displayGroup)
        }

        state.groups.append(contentsOf: newGroups)
        state.loadedPhotos.append(contentsOf: newPhotos)
        state.currentPage += 1
        state.hasMore = endIndex < scanGroups.count
        state.isLoading = false
        categoryPageStates[category] = state

        // 异步后台补齐这批分组的大小，不阻塞主线程上屏
        let groupIdsToFill = newGroups.map { $0.id }
        Task { [weak self] in
            await self?.fillGroupSizes(for: category, targetGroupIds: groupIdsToFill)
        }
    }

    /// 后台补齐各组合计大小：按组批量读取缓存尺寸，平滑更新。
    /// 回写时以最新 state 定位目标组，避免跨 await 整份覆盖吞掉并发追加的新分组。
    private func fillGroupSizes(for category: OrganizeCategory, targetGroupIds: [String]) async {
        guard let state = categoryPageStates[category] else { return }
        let targetSet = Set(targetGroupIds)

        for group in state.groups where targetSet.contains(group.id) && group.totalSize == 0 {
            if Task.isCancelled { break }

            let assets = group.loadedPhotos.map(\.asset)
            let sizes = await similarityManager.getOrFetchFileSizes(for: assets)
            let total = assets.reduce(Int64(0)) { $0 + (sizes[$1.localIdentifier] ?? 0) }

            // 期间 loadMoreGroups 可能向同一 key 追加了新分组：重读最新 state 定位回写
            if var latest = categoryPageStates[category],
               let index = latest.groups.firstIndex(where: { $0.id == group.id }),
               latest.groups[index].totalSize == 0 {
                latest.groups[index].totalSize = total
                categoryPageStates[category] = latest
            }
        }
    }

    /// 评估分组中最优保留照片得分（综合收藏保护、实况照片、分辨率与细节体积）
    private static func evaluateBestPhotoScore(for photo: PhotoAsset) -> Double {
        var score: Double = 0
        // 1. 用户收藏：最高权重（+10,000分），绝对保护用户已标记红心的素材
        if photo.isFavorite {
            score += 10_000
        }
        // 2. 实况照片：次高权重（+1,000分），具备动态与声音，价值高于普通静态图
        if photo.mediaType == .livePhoto {
            score += 1_000
        }
        // 3. 分辨率（百万像素，每百万像素 10 分）
        let megapixels = Double(photo.asset.pixelWidth * photo.asset.pixelHeight) / 1_000_000.0
        score += megapixels * 10.0
        // 4. 文件体积（同分辨率下体积越大通常代表高频细节更丰富、压缩更轻）
        if let size = PHAssetSizeHelper.getCachedSize(for: photo.asset) {
            let mb = Double(size) / (1024.0 * 1024.0)
            score += min(mb * 2.0, 50.0)
        }
        return score
    }

    func groups(for category: OrganizeCategory) -> [OrganizeGroupDisplay] {
        categoryPageStates[category]?.groups ?? []
    }

    func hasMoreGroups(for category: OrganizeCategory) -> Bool {
        categoryPageStates[category]?.hasMore ?? false
    }

    func loadMore(for category: OrganizeCategory) async {
        if category == .similar || category == .duplicates {
            await loadMoreGroups(for: category)
        } else {
            await loadMorePhotos(for: category)
        }
    }

    // MARK: - Flat Loading (screenshots, large files, low quality)

    func loadMorePhotos(for category: OrganizeCategory) async {
        guard var state = categoryPageStates[category],
              state.hasMore,
              !state.isLoading else { return }

        state.isLoading = true
        categoryPageStates[category] = state

        let startIndex = state.currentPage * OrganizeCategoryPageState.pageSize
        let endIndex = min(startIndex + OrganizeCategoryPageState.pageSize, state.allIdentifiers.count)

        guard startIndex < state.allIdentifiers.count else {
            state.hasMore = false
            state.isLoading = false
            categoryPageStates[category] = state
            return
        }

        let identifiersToLoad = Array(state.allIdentifiers[startIndex..<endIndex])
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: identifiersToLoad, options: nil)

        var assetMap: [String: PHAsset] = [:]
        fetchResult.enumerateObjects { asset, _, _ in
            assetMap[asset.localIdentifier] = asset
        }

        var newPhotos: [PhotoAsset] = []
        for identifier in identifiersToLoad {
            if let asset = assetMap[identifier] {
                newPhotos.append(PhotoAsset(asset: asset))
            }
        }

        if category == .largeFiles || category == .largeVideos || category == .screenRecordings {
            _ = await similarityManager.getOrFetchFileSizes(for: newPhotos.map(\.asset))
        }

        var latestState = categoryPageStates[category] ?? state
        latestState.loadedPhotos.append(contentsOf: newPhotos)
        latestState.currentPage += 1
        latestState.hasMore = endIndex < latestState.allIdentifiers.count
        latestState.isLoading = false
        categoryPageStates[category] = latestState
    }

    func paginatedPhotos(for category: OrganizeCategory) -> [PhotoAsset] {
        categoryPageStates[category]?.loadedPhotos ?? []
    }

    func hasMorePhotos(for category: OrganizeCategory) -> Bool {
        categoryPageStates[category]?.hasMore ?? false
    }

    func isLoadingPhotos(for category: OrganizeCategory) -> Bool {
        categoryPageStates[category]?.isLoading ?? false
    }

    func isCategoryAnalyzing(_ category: OrganizeCategory) -> Bool {
        if isAnalyzing {
            // 已有完整扫描结果时重新扫描，先保留旧数据展示，不显示“正在分析”占位
            return !hasCompletedFullScan && !completedCategories.contains(category)
        }
        if isQuickAnalyzing && (categoryStats[category] == nil || categoryStats[category] == 0) {
            return true
        }
        return false
    }

    func isCategoryLoading(_ category: OrganizeCategory) -> Bool {
        if isCategoryAnalyzing(category) { return true }
        return categoryPageStates[category]?.isLoading ?? false
    }

    func clearCategoryState(_ category: OrganizeCategory) {
        categoryPageStates.removeValue(forKey: category)
    }

    /// 全屏收藏切换后同步状态，保证返回列表后心形角标与数据源一致
    func updateFavorite(photoID: String, isFavorite: Bool) {
        for category in categoryPageStates.keys {
            guard var state = categoryPageStates[category] else { continue }
            var changed = false
            for i in 0..<state.loadedPhotos.count {
                if state.loadedPhotos[i].id == photoID {
                    state.loadedPhotos[i].isFavorite = isFavorite
                    changed = true
                }
            }
            for i in 0..<state.groups.count {
                for j in 0..<state.groups[i].loadedPhotos.count {
                    if state.groups[i].loadedPhotos[j].id == photoID {
                        state.groups[i].loadedPhotos[j].isFavorite = isFavorite
                        changed = true
                    }
                }
            }
            if changed {
                categoryPageStates[category] = state
            }
        }
    }
}
