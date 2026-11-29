import SwiftUI
import Photos

// MARK: - Year Book Calendar View
/// 翻开年份相册后的全屏月历视图：
/// 1. 遵循 App 系统浅色 / 深色模式默认页面背景；
/// 2. 使用标准系统 Liquid Glass ToolbarItem（左上角 `book.closed` +「合上」，右上角翻月箭头），无中间标题；
/// 3. 月历采用 4 列按日期顺排的大图网格，铺满可用屏幕高度，点击某天推入当天照片列表（PhotoStreamView）。
struct YearBookCalendarView: View {
    let year: Int
    @ObservedObject var manager: TimelineArchiveManager
    @ObservedObject var photoManager: PhotoManager

    @Environment(\.dismiss) private var dismiss
    @State private var selectedMonth: Int
    @State private var selectedDayItem: DailyCoverItem?

    private let maxMonthInYear: Int

    init(
        year: Int,
        manager: TimelineArchiveManager,
        photoManager: PhotoManager
    ) {
        self.year = year
        self.manager = manager
        self.photoManager = photoManager

        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        let currentMonth = calendar.component(.month, from: Date())
        let maxMonth = (year == currentYear) ? currentMonth : 12
        self.maxMonthInYear = maxMonth

        let latestActiveMonth = manager.monthsByYear[year]?.map(\.month).max() ?? maxMonth
        _selectedMonth = State(initialValue: min(latestActiveMonth, maxMonth))
    }

    private var availableMonthsRange: ClosedRange<Int> {
        1...max(1, maxMonthInYear)
    }

    var body: some View {
        ZStack {
            // 1. 使用系统默认背景（跟随浅色 / 深色模式）
            Color.pageBackground.ignoresSafeArea()

            // 2. 月份大标题 + 4 列铺满高度的日期网格
            VStack(spacing: 0) {
                monthTitleRow
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 12)

                GeometryReader { geo in
                    TabView(selection: $selectedMonth) {
                        ForEach(Array(availableMonthsRange), id: \.self) { month in
                            MonthCalendarPageView(
                                year: year,
                                month: month,
                                pageWidth: geo.size.width,
                                pageHeight: geo.size.height,
                                manager: manager,
                                onDayTap: { dayItem in
                                    selectedDayItem = dayItem
                                }
                            )
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                            .tag(month)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .task(id: selectedMonth) {
            // 预加载相邻月份，保证左右横滑时封面即刻就绪
            await manager.loadDailyCovers(year: year, month: selectedMonth)
            if selectedMonth > availableMonthsRange.lowerBound {
                await manager.loadDailyCovers(year: year, month: selectedMonth - 1)
            }
            if selectedMonth < availableMonthsRange.upperBound {
                await manager.loadDailyCovers(year: year, month: selectedMonth + 1)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dismiss()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "book.closed")
                            .font(.system(size: 15, weight: .medium))
                        Text(String(localized: "Close Album"))
                            .font(.system(size: 15, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                }
                .tint(.primary)
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        if selectedMonth > availableMonthsRange.lowerBound {
                            selectedMonth -= 1
                        }
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selectedMonth > availableMonthsRange.lowerBound ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary.opacity(0.35)))
                }
                .tint(.primary)
                .disabled(selectedMonth <= availableMonthsRange.lowerBound)

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        if selectedMonth < availableMonthsRange.upperBound {
                            selectedMonth += 1
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selectedMonth < availableMonthsRange.upperBound ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary.opacity(0.35)))
                }
                .tint(.primary)
                .disabled(selectedMonth >= availableMonthsRange.upperBound)
            }
        }
        .navigationDestination(item: $selectedDayItem) { dayItem in
            PhotoStreamView(
                streamTitle: dayTitle(for: dayItem),
                fetchPhotos: {
                    await Task.detached(priority: .userInitiated) {
                        let options = PHFetchOptions()
                        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                        options.predicate = NSPredicate(
                            format: "creationDate >= %@ AND creationDate < %@ AND isHidden == false",
                            dayItem.startDate as NSDate,
                            dayItem.endDate as NSDate
                        )
                        let result = PHAsset.fetchAssets(with: options)
                        var list: [PhotoAsset] = []
                        result.enumerateObjects { asset, _, _ in
                            list.append(PhotoAsset(asset: asset))
                        }
                        return list
                    }.value
                },
                photoManager: photoManager
            )
        }
    }

    // MARK: - 月份大标题行
    private var monthTitleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(monthDisplayTitle(month: selectedMonth))
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundColor(.primary)
                .contentTransition(.numericText())

            Text(String(year))
                .font(.system(size: 26, weight: .regular, design: .rounded))
                .foregroundColor(.secondary)

            Spacer()

            if let monthItem = manager.monthsByYear[year]?.first(where: { $0.month == selectedMonth }) {
                Text(String(localized: "\(monthItem.photoCount) Photos"))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
            }
        }
        .animation(.easeOut(duration: 0.2), value: selectedMonth)
    }

    private func monthDisplayTitle(month: Int) -> String {
        var comp = DateComponents()
        comp.year = year
        comp.month = month
        comp.day = 1
        guard let date = Calendar.current.date(from: comp) else { return "\(month)" }
        return date.formatted(.dateTime.month(.wide))
    }

    private func dayTitle(for dayItem: DailyCoverItem) -> String {
        dayItem.startDate.formatted(.dateTime.year().month().day())
    }
}

// MARK: - Month Calendar Page View
/// 4 列按日期顺排、一屏完整展示的大图月历网格（无滚动，尺寸由外层容器锁定）
private struct MonthCalendarPageView: View {
    let year: Int
    let month: Int
    let pageWidth: CGFloat
    let pageHeight: CGFloat
    @ObservedObject var manager: TimelineArchiveManager
    let onDayTap: (DailyCoverItem) -> Void

    @State private var loadedItems: [DailyCoverItem]? = nil

    private var monthCacheKey: String {
        String(format: "%04d-%02d", year, month)
    }

    private var daysInMonth: Int {
        var comp = DateComponents()
        comp.year = year
        comp.month = month
        comp.day = 1
        guard let date = Calendar.current.date(from: comp),
              let range = Calendar.current.range(of: .day, in: .month, for: date) else {
            return 30
        }
        return range.count
    }

    private var displayItems: [DailyCoverItem] {
        if let cached = manager.dailyCoversByMonth[monthCacheKey] {
            return cached
        }
        if let loadedItems {
            return loadedItems
        }
        let calendar = Calendar.current
        return (1...daysInMonth).compactMap { day in
            var comp = DateComponents()
            comp.year = year
            comp.month = month
            comp.day = day
            guard let start = calendar.date(from: comp),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else {
                return nil
            }
            return DailyCoverItem(
                year: year,
                month: month,
                day: day,
                startDate: start,
                endDate: end,
                photoCount: 0,
                coverAsset: nil
            )
        }
    }

    var body: some View {
        let columnsCount = 4
        let horizontalPadding: CGFloat = 16
        let spacing: CGFloat = 8
        let bottomPadding: CGFloat = 16
        let rowCount = max(1, Int(ceil(Double(daysInMonth) / Double(columnsCount))))
        let totalSpacing = spacing * CGFloat(max(0, rowCount - 1))
        let cellWidth = max(40, floor((pageWidth - horizontalPadding * 2 - spacing * CGFloat(columnsCount - 1)) / CGFloat(columnsCount)))
        let cellHeight = max(44, floor((pageHeight - totalSpacing - bottomPadding) / CGFloat(rowCount)))

        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: spacing), count: columnsCount),
            spacing: spacing
        ) {
            ForEach(displayItems) { item in
                DailyCalendarCell(item: item, width: cellWidth, height: cellHeight)
                    .onTapGesture {
                        guard item.hasPhotos else { return }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onDayTap(item)
                    }
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, bottomPadding)
        .frame(width: pageWidth, height: pageHeight, alignment: .top)
        .task(id: monthCacheKey) {
            if let cached = manager.dailyCoversByMonth[monthCacheKey] {
                self.loadedItems = cached
            } else {
                self.loadedItems = await manager.loadDailyCovers(year: year, month: month)
            }
        }
    }
}

// MARK: - Daily Calendar Cell
private struct DailyCalendarCell: View {
    let item: DailyCoverItem
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            if item.hasPhotos, let asset = item.coverAsset {
                DailyCellImage(asset: asset, targetPixelSize: max(width, height) * 2.5)
                    .frame(width: width, height: height)
                    .clipped()

                LinearGradient(
                    colors: [Color.black.opacity(0.45), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .center
                )
                .allowsHitTesting(false)

                Text("\(item.day)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                    .padding(7)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                    )

                Text("\(item.day)")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary.opacity(0.5))
                    .padding(7)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Daily Cell Image Loader
private struct DailyCellImage: View {
    let asset: PHAsset
    let targetPixelSize: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color(.systemGray5))
            }
        }
        .task(id: asset.localIdentifier) {
#if DEBUG
            if let preview = PreviewAssetLoader.image(named: asset.localIdentifier) {
                self.image = preview
                return
            }
#endif
            let size = max(180, min(targetPixelSize, 360))
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: size, height: size),
                contentMode: .aspectFill,
                options: options
            ) { img, _ in
                if let img {
                    self.image = img
                }
            }
        }
    }
}
