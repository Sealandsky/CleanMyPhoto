import SwiftUI
import Photos
import Combine

// MARK: - Timeline Archive Manager
/// 「时光归档」模块数据管理器：
/// 1. 毫秒级按月构建轻量日期区间索引，前台仅预加载可视区域月份封面；
/// 2. 内存字典缓存 monthsByYear，切换年份胶囊时零等待原地平滑切换；
/// 3. 完全基于原生 Swift Concurrency 与 PhotoKit，无三方依赖。
@MainActor
final class TimelineArchiveManager: ObservableObject {
    @Published private(set) var availableYears: [Int] = []
    @Published var selectedYear: Int? = nil
    @Published private(set) var monthsByYear: [Int: [TimelineMonthItem]] = [:]
    @Published private(set) var dailyCoversByMonth: [String: [DailyCoverItem]] = [:]
    @Published var yearCustomizations: [Int: YearBookCustomization] = [:]
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasLoadedOnce: Bool = false

    private struct LibrarySignature: Equatable, Sendable {
        let totalCount: Int
        let earliestDate: Date?
        let latestDate: Date?
    }

    private let customizationStorageKey = "photato_yearbook_customizations_v1"
    private let cachedYearsStorageKey = "photato_yearbook_cached_years_v1"
    private var resolvedCustomCoverCache: [Int: PHAsset] = [:]
    private var cachedYearsFromDisk: [Int]?
    private var lastLibrarySignature: LibrarySignature?
    private var activeLoadID: UUID?
    private var activeLoadTask: Task<Void, Never>?

    init() {
        loadCustomizations()
        loadCachedYears()
    }

    /// 获取当前选中年份的月份归档列表
    var currentMonths: [TimelineMonthItem] {
        guard let year = selectedYear else { return [] }
        return monthsByYear[year] ?? []
    }

    /// 初始或刷新加载时光归档（后台完成全量核对后再差分更新，避免界面闪烁旧值/跳变数字）
    func loadTimeline(forceRefresh: Bool = false) async {
        if let activeTask = activeLoadTask {
            await activeTask.value
            if !forceRefresh {
                return
            }
        }

        if hasLoadedOnce && !forceRefresh {
            return
        }

        let loadID = UUID()
        activeLoadID = loadID
        let task = Task { @MainActor [weak self] in
            await self?.performFullTimelineScan(forceRefresh: forceRefresh)
            if self?.activeLoadID == loadID {
                self?.activeLoadID = nil
                self?.activeLoadTask = nil
            }
        }
        activeLoadTask = task
        await task.value
    }

    /// 轻量校验图库是否有变化，仅在增删照片导致日期范围或数量变化时后台静默重扫
    func refreshIfLibraryChanged() async {
        guard !isLoading, activeLoadTask == nil else { return }
        guard hasLoadedOnce else {
            await loadTimeline()
            return
        }

        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }

        let currentSignature = await Task.detached(priority: .utility) {
            Self.fetchLibrarySignature()
        }.value

        guard currentSignature != lastLibrarySignature else { return }
        await loadTimeline(forceRefresh: true)
    }

    /// 切换选中年份
    func selectYear(_ year: Int) async {
        guard selectedYear != year else { return }
        selectedYear = year
        if monthsByYear[year] == nil {
            await loadMonths(for: year)
        }
    }

    /// 一次性预加载所有年份数据（供「全部年份 / 年度相册书架」使用），并过滤掉全年无照片的空年份
    func loadAllYears() async {
        if let activeTask = activeLoadTask {
            await activeTask.value
            return
        }
        if !hasLoadedOnce {
            await loadTimeline()
            return
        }

        for year in availableYears where monthsByYear[year] == nil {
            await loadMonths(for: year)
        }

        let nonEmptyYears = availableYears.filter { year in
            !(monthsByYear[year]?.isEmpty ?? true)
        }
        if nonEmptyYears != availableYears {
            availableYears = nonEmptyYears
            saveCachedYears(nonEmptyYears)
            if let current = selectedYear, !nonEmptyYears.contains(current) {
                selectedYear = nonEmptyYears.first
            }
        }
    }

    private func performFullTimelineScan(forceRefresh: Bool) async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            return
        }
        guard status == .authorized || status == .limited else {
            availableYears = []
            selectedYear = nil
            monthsByYear = [:]
            dailyCoversByMonth = [:]
            saveCachedYears([])
            hasLoadedOnce = true
            isLoading = false
            return
        }

        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }

        let snapshot = await Task.detached(priority: .userInitiated) { () -> (years: [Int], monthsByYear: [Int: [TimelineMonthItem]], signature: LibrarySignature) in
            let signature = Self.fetchLibrarySignature()
            guard let earliest = signature.earliestDate, let latest = signature.latestDate else {
                return ([], [:], signature)
            }

            let calendar = Calendar.current
            let startYear = calendar.component(.year, from: earliest)
            let endYear = calendar.component(.year, from: latest)
            let minYear = min(startYear, endYear)
            let maxYear = max(startYear, endYear)
            let candidateYears = Array((minYear...maxYear).reversed())

            var nonEmptyYears: [Int] = []
            var scannedMonths: [Int: [TimelineMonthItem]] = [:]

            for year in candidateYears {
                let items = Self.fetchMonths(for: year, calendar: calendar)
                scannedMonths[year] = items
                if !items.isEmpty {
                    nonEmptyYears.append(year)
                }
            }

            return (nonEmptyYears, scannedMonths, signature)
        }.value

        lastLibrarySignature = snapshot.signature
        if forceRefresh {
            dailyCoversByMonth.removeAll()
        }
        monthsByYear = snapshot.monthsByYear

        if availableYears != snapshot.years {
            availableYears = snapshot.years
        }
        if cachedYearsFromDisk != snapshot.years {
            saveCachedYears(snapshot.years)
        }

        let nextSelected = selectedYear.flatMap { snapshot.years.contains($0) ? $0 : nil } ?? snapshot.years.first
        if selectedYear != nextSelected {
            selectedYear = nextSelected
        }
    }

    /// 提取指定年份的 12 个月份归档（仅保留照片数 > 0 的月份）
    private func loadMonths(for year: Int) async {
        if monthsByYear[year] != nil { return }

        let items = await Task.detached(priority: .userInitiated) {
            Self.fetchMonths(for: year, calendar: Calendar.current)
        }.value

        self.monthsByYear[year] = items
    }

    nonisolated private static func fetchLibrarySignature() -> LibrarySignature {
        let allOptions = PHFetchOptions()
        allOptions.predicate = NSPredicate(format: "isHidden == false")
        let totalCount = PHAsset.fetchAssets(with: allOptions).count

        let earliestOptions = PHFetchOptions()
        earliestOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        earliestOptions.fetchLimit = 1
        earliestOptions.predicate = NSPredicate(format: "isHidden == false AND creationDate != nil")
        let earliest = PHAsset.fetchAssets(with: earliestOptions).firstObject?.creationDate

        let latestOptions = PHFetchOptions()
        latestOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        latestOptions.fetchLimit = 1
        latestOptions.predicate = NSPredicate(format: "isHidden == false AND creationDate != nil")
        let latest = PHAsset.fetchAssets(with: latestOptions).firstObject?.creationDate

        return LibrarySignature(totalCount: totalCount, earliestDate: earliest, latestDate: latest)
    }

    nonisolated private static func fetchMonths(for year: Int, calendar: Calendar) -> [TimelineMonthItem] {
        var list: [TimelineMonthItem] = []

        for month in (1...12).reversed() {
            var startComponents = DateComponents()
            startComponents.year = year
            startComponents.month = month
            startComponents.day = 1

            guard let startDate = calendar.date(from: startComponents),
                  let endDate = calendar.date(byAdding: .month, value: 1, to: startDate) else {
                continue
            }

            let options = PHFetchOptions()
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate < %@ AND isHidden == false",
                startDate as NSDate,
                endDate as NSDate
            )
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

            let result = PHAsset.fetchAssets(with: options)
            let count = result.count
            if count > 0 {
                let cover = result.firstObject
                let monthName = startDate.formatted(.dateTime.month())
                let item = TimelineMonthItem(
                    id: "\(year)-\(month)",
                    year: year,
                    month: month,
                    monthName: monthName,
                    photoCount: count,
                    coverAsset: cover,
                    startDate: startDate,
                    endDate: endDate
                )
                list.append(item)
            }
        }
        return list
    }

    // MARK: - 年份相册书本外观与每日封面加载

    /// 获取指定年份书本的书脊配色
    func yearBookSpinePalette(for year: Int) -> YearBookSpinePalette {
        if let custom = yearCustomizations[year],
           let palette = YearBookSpinePalette(rawValue: custom.spineColorID) {
            return palette
        }
        return YearBookSpinePalette.defaultPalette(for: year)
    }

    /// 获取指定年份书本的封面 PHAsset（优先自定义封面，其次取当年最近有照片月份的封面）
    func yearBookCoverAsset(for year: Int) -> PHAsset? {
        if let customID = yearCustomizations[year]?.customCoverAssetID {
            if let cached = resolvedCustomCoverCache[year], cached.localIdentifier == customID {
                return cached
            }
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [customID], options: nil)
            if let asset = fetched.firstObject {
                resolvedCustomCoverCache[year] = asset
                return asset
            }
        }
        return monthsByYear[year]?.first(where: { $0.coverAsset != nil })?.coverAsset
    }

    /// 获取年份书本封面上堆叠拍立得使用的 1~3 张代表照片（首张为封面主图，其余从当年不同月份中挑选）
    func yearBookPolaroidAssets(for year: Int) -> [PHAsset] {
        var result: [PHAsset] = []
        var seenIDs = Set<String>()

        if let mainCover = yearBookCoverAsset(for: year) {
            result.append(mainCover)
            seenIDs.insert(mainCover.localIdentifier)
        }

        if let months = monthsByYear[year] {
            for item in months {
                guard result.count < 3 else { break }
                if let asset = item.coverAsset, seenIDs.insert(asset.localIdentifier).inserted {
                    result.append(asset)
                }
            }
        }
        return result
    }

    /// 更新指定年份书本的自定义封面或书脊配色
    func updateYearCustomization(year: Int, spineColorID: String? = nil, customCoverAssetID: String? = nil, clearCustomCover: Bool = false) {
        var current = yearCustomizations[year] ?? YearBookCustomization(
            spineColorID: YearBookSpinePalette.defaultPalette(for: year).rawValue,
            customCoverAssetID: nil
        )
        if let spineColorID {
            current.spineColorID = spineColorID
        }
        if clearCustomCover {
            current.customCoverAssetID = nil
            resolvedCustomCoverCache.removeValue(forKey: year)
        } else if let customCoverAssetID {
            current.customCoverAssetID = customCoverAssetID
            resolvedCustomCoverCache.removeValue(forKey: year)
        }
        yearCustomizations[year] = current
        saveCustomizations()
    }

    /// 重置指定年份书本的外观为默认
    func resetYearCustomization(year: Int) {
        yearCustomizations.removeValue(forKey: year)
        resolvedCustomCoverCache.removeValue(forKey: year)
        saveCustomizations()
    }

    /// 异步拉取指定年份的精选候选照片（优先收藏，其次按时间倒序取前 60 张），用于封面选择器
    func fetchYearCandidateAssets(for year: Int) async -> [PHAsset] {
        let calendar = Calendar.current
        var startComp = DateComponents()
        startComp.year = year
        startComp.month = 1
        startComp.day = 1
        guard let startDate = calendar.date(from: startComp),
              let endDate = calendar.date(byAdding: .year, value: 1, to: startDate) else {
            return []
        }

        return await Task.detached(priority: .userInitiated) {
            var candidates: [PHAsset] = []
            var seenIDs = Set<String>()

            // 1. 优先拉取当年收藏的照片
            let favOptions = PHFetchOptions()
            favOptions.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate < %@ AND isHidden == false AND isFavorite == true",
                startDate as NSDate,
                endDate as NSDate
            )
            favOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            favOptions.fetchLimit = 30
            let favResult = PHAsset.fetchAssets(with: favOptions)
            favResult.enumerateObjects { asset, _, _ in
                if seenIDs.insert(asset.localIdentifier).inserted {
                    candidates.append(asset)
                }
            }

            // 2. 补充当年最新照片至最多 60 张
            if candidates.count < 60 {
                let recentOptions = PHFetchOptions()
                recentOptions.predicate = NSPredicate(
                    format: "creationDate >= %@ AND creationDate < %@ AND isHidden == false",
                    startDate as NSDate,
                    endDate as NSDate
                )
                recentOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                recentOptions.fetchLimit = 60
                let recentResult = PHAsset.fetchAssets(with: recentOptions)
                recentResult.enumerateObjects { asset, _, stop in
                    if seenIDs.insert(asset.localIdentifier).inserted {
                        candidates.append(asset)
                    }
                    if candidates.count >= 60 {
                        stop.pointee = true
                    }
                }
            }
            return candidates
        }.value
    }

    /// 按「yyyy-MM」拉取并缓存该月每一天的封面（收藏优先，否则取当天首张照片）
    @discardableResult
    func loadDailyCovers(year: Int, month: Int) async -> [DailyCoverItem] {
        let key = String(format: "%04d-%02d", year, month)
        if let cached = dailyCoversByMonth[key] {
            return cached
        }

        let calendar = Calendar.current
        var startComponents = DateComponents()
        startComponents.year = year
        startComponents.month = month
        startComponents.day = 1

        guard let monthStart = calendar.date(from: startComponents),
              let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart) else {
            return []
        }

        let items = await Task.detached(priority: .userInitiated) { () -> [DailyCoverItem] in
            let options = PHFetchOptions()
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate < %@ AND isHidden == false",
                monthStart as NSDate,
                monthEnd as NSDate
            )
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

            let result = PHAsset.fetchAssets(with: options)

            // 按日分组统计：记录总数、首个收藏照片、首张照片
            var countByDay: [Int: Int] = [:]
            var favoriteByDay: [Int: PHAsset] = [:]
            var firstByDay: [Int: PHAsset] = [:]

            result.enumerateObjects { asset, _, _ in
                guard let creationDate = asset.creationDate else { return }
                let day = calendar.component(.day, from: creationDate)
                countByDay[day, default: 0] += 1
                if firstByDay[day] == nil {
                    firstByDay[day] = asset
                }
                if asset.isFavorite && favoriteByDay[day] == nil {
                    favoriteByDay[day] = asset
                }
            }

            var dailyItems: [DailyCoverItem] = []
            dailyItems.reserveCapacity(dayRange.count)

            for day in dayRange {
                var dayComp = DateComponents()
                dayComp.year = year
                dayComp.month = month
                dayComp.day = day
                guard let dayStart = calendar.date(from: dayComp),
                      let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                    continue
                }
                let count = countByDay[day] ?? 0
                let cover = favoriteByDay[day] ?? firstByDay[day]
                dailyItems.append(
                    DailyCoverItem(
                        year: year,
                        month: month,
                        day: day,
                        startDate: dayStart,
                        endDate: dayEnd,
                        photoCount: count,
                        coverAsset: cover
                    )
                )
            }
            return dailyItems
        }.value

        dailyCoversByMonth[key] = items
        return items
    }

    private func loadCachedYears() {
        guard let stored = UserDefaults.standard.array(forKey: cachedYearsStorageKey) as? [Int] else {
            return
        }
        let normalized = Array(Set(stored)).sorted(by: >)
        cachedYearsFromDisk = normalized
        guard !normalized.isEmpty else { return }
        availableYears = normalized
        selectedYear = normalized.first
    }

    private func saveCachedYears(_ years: [Int]) {
        let normalized = Array(Set(years)).sorted(by: >)
        if normalized.isEmpty {
            UserDefaults.standard.removeObject(forKey: cachedYearsStorageKey)
        } else {
            UserDefaults.standard.set(normalized, forKey: cachedYearsStorageKey)
        }
        cachedYearsFromDisk = normalized
    }

    private func loadCustomizations() {
        guard let data = UserDefaults.standard.data(forKey: customizationStorageKey),
              let decoded = try? JSONDecoder().decode([Int: YearBookCustomization].self, from: data) else {
            return
        }
        yearCustomizations = decoded
    }

    private func saveCustomizations() {
        if let data = try? JSONEncoder().encode(yearCustomizations) {
            UserDefaults.standard.set(data, forKey: customizationStorageKey)
        }
    }
}
