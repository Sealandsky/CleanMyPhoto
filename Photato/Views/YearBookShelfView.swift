import SwiftUI
import Photos

// MARK: - Spine Palette Color Extension
extension YearBookSpinePalette {
    /// 封面主色（高明度清透色调）
    var color: Color {
        switch self {
        case .periwinkle: return Color(red: 0.42, green: 0.55, blue: 1.00)
        case .blush:      return Color(red: 1.00, green: 0.84, blue: 0.88)
        case .mint:       return Color(red: 0.24, green: 0.81, blue: 0.56)
        case .sky:        return Color(red: 0.54, green: 0.77, blue: 1.00)
        case .lavender:   return Color(red: 0.83, green: 0.78, blue: 1.00)
        case .peach:      return Color(red: 1.00, green: 0.73, blue: 0.62)
        case .butter:     return Color(red: 1.00, green: 0.94, blue: 0.66)
        case .ivory:      return Color(red: 0.98, green: 0.97, blue: 0.95)
        }
    }

    /// 左侧书脊纯色（高饱和干净的深一阶同色系，不用黑遮罩防发灰发脏）
    var spineColor: Color {
        switch self {
        case .periwinkle: return Color(red: 0.29, green: 0.42, blue: 0.92)
        case .blush:      return Color(red: 0.96, green: 0.66, blue: 0.73)
        case .mint:       return Color(red: 0.15, green: 0.69, blue: 0.45)
        case .sky:        return Color(red: 0.35, green: 0.64, blue: 0.96)
        case .lavender:   return Color(red: 0.67, green: 0.60, blue: 0.96)
        case .peach:      return Color(red: 0.96, green: 0.55, blue: 0.40)
        case .butter:     return Color(red: 0.95, green: 0.81, blue: 0.34)
        case .ivory:      return Color(red: 0.90, green: 0.87, blue: 0.82)
        }
    }

    /// 封面与内衬上的文字前景色（确保高明度浅色封面的清晰度）
    var coverInkColor: Color {
        switch self {
        case .periwinkle, .mint:
            return .white
        case .blush:
            return Color(red: 0.45, green: 0.18, blue: 0.26)
        case .sky:
            return Color(red: 0.03, green: 0.13, blue: 0.26)
        case .lavender:
            return Color(red: 0.20, green: 0.14, blue: 0.38)
        case .peach:
            return Color(red: 0.38, green: 0.15, blue: 0.09)
        case .butter:
            return Color(red: 0.35, green: 0.27, blue: 0.05)
        case .ivory:
            return Color(red: 0.18, green: 0.17, blue: 0.17)
        }
    }

    /// 底部主操作按钮填充色（确保按钮文字 `coverInkColor` 与底色、以及底色与暖杏背景之间均有清晰对比度）
    var actionButtonColor: Color {
        switch self {
        case .ivory:
            return color
        case .mint:
            return Color(red: 0.11, green: 0.60, blue: 0.38)
        default:
            return spineColor
        }
    }

    var displayName: String {
        switch self {
        case .periwinkle: return String(localized: "Periwinkle")
        case .blush:      return String(localized: "Blush")
        case .mint:       return String(localized: "Mint")
        case .sky:        return String(localized: "Sky")
        case .lavender:   return String(localized: "Lavender")
        case .peach:      return String(localized: "Peach")
        case .butter:     return String(localized: "Butter")
        case .ivory:      return String(localized: "Ivory")
        }
    }
}

// MARK: - Year Book Shelf View
/// 「岁月足迹 / 时光归档」3D 年份相册书架视图：
/// 采用统一的连续进度 `carouselProgress` 同时驱动上方 3D 相册书架与下方年份时间轴，
/// 实现 120fps 跟手拖动、橡皮筋回弹、平滑惯性落位与精准震动反馈。
struct YearBookShelfView: View {
    @ObservedObject var manager: TimelineArchiveManager
    @ObservedObject var photoManager: PhotoManager

    /// 连续滚动进度（0.0 ~ Double(years.count - 1)），同时控制上方相册与下方时间轴
    @State private var carouselProgress: CGFloat = 0
    /// 拖动起始时的基准进度、起始位移与起始时间（消除起步卡顿并识别快滑手势）
    @State private var dragStartProgress: CGFloat? = nil
    @State private var dragStartTranslationX: CGFloat = 0
    @State private var dragStartTime: Date? = nil
    @GestureState private var isDraggingBooks: Bool = false
    /// 拖动结束触发震动反馈的最近年份索引
    @State private var lastFeedbackIndex: Int = 0
    @State private var selectionFeedback = UISelectionFeedbackGenerator()

    @State private var flippedYear: Int?
    @State private var presentedCalendarYear: YearSheetIdentifier?
    @State private var customizingYear: Int?
    @State private var hasSyncedInitialYear = false
    @Namespace private var bookTransitionNamespace

    private var years: [Int] {
        manager.availableYears.filter { year in
            guard let months = manager.monthsByYear[year] else { return true }
            return !months.isEmpty
        }
    }

    private var activeIndex: Int {
        guard !years.isEmpty else { return 0 }
        return min(max(0, Int(round(carouselProgress))), years.count - 1)
    }

    private var activeYear: Int? {
        guard years.indices.contains(activeIndex) else { return nil }
        return years[activeIndex]
    }

    private var activePalette: YearBookSpinePalette {
        guard let year = activeYear else { return .periwinkle }
        return manager.yearBookSpinePalette(for: year)
    }

    private var activeSpineColor: Color {
        activePalette.actionButtonColor
    }

    private var yearSubtitleColor: Color {
        Color(red: 0x56 / 255.0, green: 0x73 / 255.0, blue: 0x9A / 255.0)
    }

    var body: some View {
        ZStack {
            // 1. 轻盈低饱和的浅蓝暖杏渐变背景
            LinearGradient(
                stops: [
                    Gradient.Stop(color: Color(red: 0.72, green: 0.81, blue: 0.93), location: 0.00),
                    Gradient.Stop(color: Color(red: 0.99, green: 0.91, blue: 0.84), location: 1.00),
                ],
                startPoint: UnitPoint(x: 0.5, y: 0),
                endPoint: UnitPoint(x: 0.5, y: 1)
            )
            .ignoresSafeArea()

            // 2. 书架主体
            if years.isEmpty && manager.hasLoadedOnce {
                ContentUnavailableView(
                    String(localized: "No Photos"),
                    systemImage: "photo.on.rectangle.angled"
                )
                .foregroundStyle(yearSubtitleColor)
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 10)

                    booksCarousel
                        .frame(maxHeight: 430)

                    if let year = activeYear {
                        bottomActionBar(for: year)
                            .padding(.top, 18)
                    }

                    Spacer(minLength: 18)

                    if years.count > 1 {
                        YearRulerTimelineView(
                            years: years,
                            progress: $carouselProgress,
                            onSelectYearIndex: { targetIndex in
                                snapToIndex(targetIndex, triggerHaptic: true)
                            },
                            onCrossingIndex: { newIndex in
                                triggerTickFeedback(for: newIndex)
                            }
                        )
                        .padding(.bottom, 18)
                    }
                }
            }
        }
        .background(
            ShelfInteractivePopConfigurator()
                .frame(width: 0, height: 0)
        )
        .navigationTitle(String(localized: "Annual Albums"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.light, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .navigationDestination(item: $presentedCalendarYear) { item in
            YearBookCalendarView(
                year: item.year,
                manager: manager,
                photoManager: photoManager
            )
            .navigationTransition(.zoom(sourceID: item.year, in: bookTransitionNamespace))
        }
        .onChange(of: presentedCalendarYear) { _, newValue in
            if newValue == nil {
                withAnimation(.spring(response: 0.72, dampingFraction: 0.88).delay(0.28)) {
                    flippedYear = nil
                }
            }
        }
        .sheet(item: Binding(
            get: { customizingYear.map { YearSheetIdentifier(year: $0) } },
            set: { customizingYear = $0?.year }
        )) { item in
            YearBookCustomizeSheet(year: item.year, manager: manager)
        }
        .task {
            selectionFeedback.prepare()
            syncInitialYearIfNeeded()
            await manager.loadAllYears()
        }
        .onChange(of: years) { oldYears, newYears in
            // 过滤空年份导致数组变化时，保持用户当前停驻的年份，绝不跳回第一个
            guard hasSyncedInitialYear else {
                syncInitialYearIfNeeded()
                return
            }
            let currentIdx = min(max(0, Int(round(carouselProgress))), max(0, oldYears.count - 1))
            if oldYears.indices.contains(currentIdx),
               let preservedIdx = newYears.firstIndex(of: oldYears[currentIdx]) {
                carouselProgress = CGFloat(preservedIdx)
                lastFeedbackIndex = preservedIdx
            } else {
                let clamped = min(max(0, activeIndex), max(0, newYears.count - 1))
                carouselProgress = CGFloat(clamped)
                lastFeedbackIndex = clamped
            }
        }
    }

    private func syncInitialYearIfNeeded() {
        guard !years.isEmpty, !hasSyncedInitialYear else { return }
        hasSyncedInitialYear = true
        if let selected = manager.selectedYear,
           let idx = years.firstIndex(of: selected) {
            carouselProgress = CGFloat(idx)
            lastFeedbackIndex = idx
        } else {
            carouselProgress = 0
            lastFeedbackIndex = 0
        }
    }

    // MARK: - 横滑 3D 书架（连续进度驱动，120Hz 跟手 + 3D 景深）
    private var booksCarousel: some View {
        GeometryReader { geo in
            let verticalPadding: CGFloat = 20
            let maxBookHeight = max(240, geo.size.height - verticalPadding * 2)
            let bookWidth = min(geo.size.width * 0.65, 276)
            let bookHeight = min(bookWidth / 0.70, maxBookHeight)
            let adjustedWidth = bookHeight * 0.70
            let bookStride = adjustedWidth * 1.04

            ZStack {
                // 仅在翻开或展开期间亮起与扉页同色的实心圆角锚点（平时全透明不占位），
                // 确保原生 Zoom 退场时 UIKit 交叉淡入的是实心扉页而非透明空白，避免月历在中途提前闪消。
                ForEach(years, id: \.self) { year in
                    let isActiveTransitionTarget = (flippedYear == year || presentedCalendarYear?.year == year)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.98, green: 0.97, blue: 0.94))
                        .frame(width: adjustedWidth, height: bookHeight)
                        .allowsHitTesting(false)
                        .opacity(isActiveTransitionTarget ? 1.0 : 0.0)
                        .matchedTransitionSource(id: year, in: bookTransitionNamespace) { source in
                            source.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                }

                ForEach(Array(years.enumerated()), id: \.element) { idx, year in
                    let delta = CGFloat(idx) - carouselProgress
                    // 仅渲染当前可见窗口内的书本（前后各 2 本），保证大量年份时依旧满帧流畅
                    if abs(delta) <= 2.5 {
                        let absDelta = abs(delta)
                        let scale = max(0.82, 1.0 - min(absDelta, 1.0) * 0.16)
                        let rotation = max(-16.0, min(16.0, Double(delta) * -12.0))
                        let isCoverFlipped = (flippedYear == year)

                        YearBookCardView(
                            year: year,
                            width: adjustedWidth,
                            height: bookHeight,
                            polaroidAssets: manager.yearBookPolaroidAssets(for: year),
                            palette: manager.yearBookSpinePalette(for: year),
                            subtitle: subtitleText(
                                monthCount: (manager.monthsByYear[year] ?? []).count,
                                photoCount: (manager.monthsByYear[year] ?? []).reduce(0) { $0 + $1.photoCount }
                            ),
                            isCoverFlipped: isCoverFlipped,
                            onCustomizeTap: {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                customizingYear = year
                            }
                        )
                        .scaleEffect(scale)
                        .rotation3DEffect(
                            .degrees(rotation),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.55
                        )
                        .offset(x: delta * bookStride)
                        .zIndex(Double(100) - Double(absDelta))
                        .onTapGesture {
                            if idx == activeIndex {
                                openBook(year: year)
                            } else {
                                snapToIndex(idx, triggerHaptic: true)
                            }
                        }
                        .contextMenu {
                            Button {
                                customizingYear = year
                            } label: {
                                Label(String(localized: "Customize Cover & Spine"), systemImage: "paintbrush")
                            }
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .updating($isDraggingBooks) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        guard !years.isEmpty else { return }
                        // 左侧屏幕边缘留给系统边缘侧滑返回，中间区域专注横滑相册
                        if dragStartProgress == nil {
                            guard value.startLocation.x >= 24 else { return }
                            dragStartProgress = carouselProgress
                            dragStartTranslationX = value.translation.width
                            dragStartTime = value.time
                            selectionFeedback.prepare()
                        }
                        guard let start = dragStartProgress else { return }
                        let effectiveTranslation = value.translation.width - dragStartTranslationX
                        let raw = start - (effectiveTranslation / bookStride)

                        // 单次横滑仅在 ±1 本内 1:1 跟手，超出范围施加柔性阻尼，防止快速横滑连滚多本
                        let relativeDelta = raw - start
                        let boundedRelative: CGFloat
                        if relativeDelta > 1.0 {
                            boundedRelative = 1.0 + (relativeDelta - 1.0) * 0.22
                        } else if relativeDelta < -1.0 {
                            boundedRelative = -1.0 + (relativeDelta + 1.0) * 0.22
                        } else {
                            boundedRelative = relativeDelta
                        }
                        carouselProgress = rubberBandedProgress(start + boundedRelative, maxIndex: years.count - 1)

                        let currentIdx = min(max(0, Int(round(carouselProgress))), years.count - 1)
                        if currentIdx != lastFeedbackIndex {
                            triggerTickFeedback(for: currentIdx)
                        }
                    }
                    .onEnded { value in
                        guard !years.isEmpty, let start = dragStartProgress else {
                            dragStartProgress = nil
                            dragStartTranslationX = 0
                            dragStartTime = nil
                            return
                        }
                        let startTx = dragStartTranslationX
                        let startTime = dragStartTime
                        dragStartProgress = nil
                        dragStartTranslationX = 0
                        dragStartTime = nil

                        let maxIdx = years.count - 1
                        let startIdx = min(max(0, Int(round(start))), maxIdx)
                        let effectiveTranslation = value.translation.width - startTx
                        let currentRaw = start - (effectiveTranslation / bookStride)
                        let duration = startTime.map { value.time.timeIntervalSince($0) } ?? 1.0
                        let velocityX = value.velocity.width
                        let predictedTail = value.predictedEndTranslation.width - value.translation.width

                        // 快速横滑仅识别切换相邻 1 本，不响应连续多本滚动
                        let isFastSwipe = abs(velocityX) >= 220
                            || abs(predictedTail) >= 45
                            || (duration < 0.35 && abs(effectiveTranslation) >= 28)

                        let rawTargetIdx: Int
                        if isFastSwipe {
                            rawTargetIdx = singleStepBookTarget(
                                startIndex: startIdx,
                                maxIndex: maxIdx,
                                velocityX: velocityX,
                                translationX: effectiveTranslation
                            )
                        } else {
                            rawTargetIdx = Int(round(currentRaw))
                        }

                        let singleStepClamped = min(max(rawTargetIdx, max(0, startIdx - 1)), min(maxIdx, startIdx + 1))
                        snapToIndex(singleStepClamped, triggerHaptic: singleStepClamped != lastFeedbackIndex)
                    }
            )
            .onChange(of: isDraggingBooks) { _, dragging in
                if !dragging, dragStartProgress != nil {
                    dragStartProgress = nil
                    dragStartTranslationX = 0
                    dragStartTime = nil
                    snapToIndex(activeIndex, triggerHaptic: false)
                }
            }
        }
    }

    // MARK: - 底部操作栏（居中大号「翻开相册」按钮，文字与图标跟随当前书本年份配色）
    private func bottomActionBar(for year: Int) -> some View {
        Button {
            openBook(year: year)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "book.pages.fill")
                    .font(.system(size: 17, weight: .semibold))
                Text(String(localized: "Open Album"))
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
            }
            .foregroundColor(activePalette.coverInkColor)
            .padding(.horizontal, 36)
            .frame(height: 54)
            .background(
                Capsule()
                    .fill(activeSpineColor)
            )
            .shadow(color: activeSpineColor.opacity(0.32), radius: 12, x: 0, y: 6)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 统一吸附与触感反馈
    private func snapToIndex(_ index: Int, triggerHaptic: Bool) {
        guard !years.isEmpty else { return }
        let clamped = min(max(0, index), years.count - 1)
        if triggerHaptic {
            triggerTickFeedback(for: clamped)
        } else {
            lastFeedbackIndex = clamped
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            carouselProgress = CGFloat(clamped)
        }
    }

    private func triggerTickFeedback(for index: Int) {
        guard lastFeedbackIndex != index else { return }
        lastFeedbackIndex = index
        selectionFeedback.selectionChanged()
        selectionFeedback.prepare()
    }

    private func rubberBandedProgress(_ raw: CGFloat, maxIndex: Int) -> CGFloat {
        let upper = CGFloat(max(0, maxIndex))
        if raw < 0 {
            return raw * 0.28
        } else if raw > upper {
            return upper + (raw - upper) * 0.28
        }
        return raw
    }

    // MARK: - 立体翻开 + 原生 120fps Zoom 转场
    private func openBook(year: Int) {
        guard presentedCalendarYear == nil else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        withAnimation(.spring(response: 0.56, dampingFraction: 0.86)) {
            flippedYear = year
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard flippedYear == year else { return }
            presentedCalendarYear = YearSheetIdentifier(year: year)
        }
    }

    private func subtitleText(monthCount: Int, photoCount: Int) -> String {
        String(localized: "\(monthCount) Months · \(photoCount) Photos")
    }
}

private struct YearSheetIdentifier: Identifiable, Hashable {
    let year: Int
    var id: Int { year }
}

// MARK: - Single-Step Swipe Helper
/// 根据横滑方向将快速横滑收敛为最多切换相邻 1 本的目标索引。
private func singleStepBookTarget(
    startIndex: Int,
    maxIndex: Int,
    velocityX: CGFloat,
    translationX: CGFloat
) -> Int {
    let directionSource = abs(velocityX) >= 120 ? velocityX : translationX
    let step: Int
    if directionSource < 0 {
        step = 1
    } else if directionSource > 0 {
        step = -1
    } else {
        step = 0
    }
    return min(max(0, startIndex + step), maxIndex)
}

// MARK: - Year Ruler Timeline View
/// 底部刻度尺时间轴（每一大格代表一年，中间点缀精细副刻度，与上方 3D 相册共享同一 `progress` 连续驱动）：
/// 1. `yearSpacing = 36pt` 配合零死区 `minimumDistance: 0` 手势，手指横向拨动时 1:1 跟手响应，不会一划连跳多本；
/// 2. 每经过一个年份刻度触发一次轻微震动反馈；
/// 3. 轻点任意刻度支持精准跳转，松手时施加温和阻尼惯性就近吸附。
private struct YearRulerTimelineView: View {
    let years: [Int]
    @Binding var progress: CGFloat
    let onSelectYearIndex: (Int) -> Void
    let onCrossingIndex: (Int) -> Void

    @State private var dragStartProgress: CGFloat? = nil
    @State private var dragStartTranslationX: CGFloat? = nil
    @State private var dragStartTime: Date? = nil
    @State private var lastTranslationX: CGFloat = 0
    @State private var unbandedRawProgress: CGFloat = 0
    @State private var peakVelocityX: CGFloat = 0
    @GestureState private var isDraggingRuler: Bool = false
    @State private var lastCrossedIndex: Int = 0

    private let yearSpacing: CGFloat = 36

    private var currentActiveIndex: Int {
        guard !years.isEmpty else { return 0 }
        return min(max(0, Int(round(progress))), years.count - 1)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 动态刻度轨：哪个年份节点来到中央，该刻度自身平滑变橙并加长
                HStack(spacing: 0) {
                    ForEach(0..<years.count, id: \.self) { idx in
                        let distance = abs(CGFloat(idx) - progress)
                        // proximity: 中央时为 1.0，离开中心 0.5 格后渐变为 0
                        let proximity = max(0, 1.0 - distance * 2.0)
                        let tickHeight = 14.0 + 10.0 * proximity
                        let tickWidth = 2.0 + 0.75 * proximity

                        Color.clear
                            .frame(width: yearSpacing, height: 36)
                            .overlay {
                                RoundedRectangle(cornerRadius: tickWidth / 2, style: .continuous)
                                    .fill(
                                        proximity > 0.35
                                            ? Color.orange.opacity(0.68 + 0.32 * proximity)
                                            : Color.primary.opacity(max(0.22, 0.40 - Double(distance) * 0.03))
                                    )
                                    .frame(width: tickWidth, height: tickHeight)
                            }
                            .overlay {
                                // 年份刻度之间的 2 个精细副刻度，强化标尺密度与跟手视觉参考
                                if idx < years.count - 1 {
                                    ForEach(1...2, id: \.self) { subStep in
                                        RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                                            .fill(Color.primary.opacity(0.15))
                                            .frame(width: 1.5, height: 7)
                                            .offset(x: yearSpacing * (CGFloat(subStep) / 3.0))
                                    }
                                }
                            }
                    }
                }
                // 居中对齐第 0 个刻度后，随 progress 向左平移
                .offset(x: ((CGFloat(years.count - 1) * 0.5) - progress) * yearSpacing)
                .frame(width: geo.size.width, height: 36)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
            .frame(width: geo.size.width, height: 38)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDraggingRuler) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        guard !years.isEmpty else { return }
                        if dragStartProgress == nil {
                            guard value.startLocation.x >= 24 else { return }
                            dragStartProgress = progress
                            dragStartTime = value.time
                            unbandedRawProgress = progress
                            peakVelocityX = 0
                            lastCrossedIndex = currentActiveIndex
                        }
                        guard dragStartProgress != nil else { return }

                        // 超过 5pt 才正式进入拖动，并记录阈值锚点实现零跳变 1:1 跟手
                        if dragStartTranslationX == nil {
                            guard abs(value.translation.width) >= 5 else { return }
                            dragStartTranslationX = value.translation.width
                            lastTranslationX = value.translation.width
                            dragStartTime = value.time
                        }
                        guard dragStartTranslationX != nil else { return }

                        let stepDx = value.translation.width - lastTranslationX
                        lastTranslationX = value.translation.width

                        // 慢速拖动 1:1 严格跟手；高速快拨施加速率阻尼，防止快速横滑连滚多本
                        let speed = abs(value.velocity.width)
                        peakVelocityX = max(peakVelocityX, speed)
                        let speedGain: CGFloat = speed <= 320 ? 1.0 : max(0.14, 240.0 / speed)
                        unbandedRawProgress -= (stepDx * speedGain) / yearSpacing

                        let upper = CGFloat(years.count - 1)
                        if unbandedRawProgress < 0 {
                            progress = unbandedRawProgress * 0.25
                        } else if unbandedRawProgress > upper {
                            progress = upper + (unbandedRawProgress - upper) * 0.25
                        } else {
                            progress = unbandedRawProgress
                        }

                        let newIdx = min(max(0, Int(round(progress))), years.count - 1)
                        if newIdx != lastCrossedIndex {
                            lastCrossedIndex = newIdx
                            onCrossingIndex(newIdx)
                        }
                    }
                    .onEnded { value in
                        guard !years.isEmpty, let start = dragStartProgress else {
                            dragStartProgress = nil
                            dragStartTranslationX = nil
                            dragStartTime = nil
                            return
                        }
                        let anchorTx = dragStartTranslationX
                        let startTime = dragStartTime
                        let rawAtRelease = unbandedRawProgress
                        let peakSpeed = peakVelocityX
                        dragStartProgress = nil
                        dragStartTranslationX = nil
                        dragStartTime = nil
                        peakVelocityX = 0

                        guard let anchorTx else {
                            let centerOffset = value.startLocation.x - (geo.size.width * 0.5)
                            let tappedFloat = start + (centerOffset / yearSpacing)
                            let tappedIdx = min(max(0, Int(round(tappedFloat))), years.count - 1)
                            onSelectYearIndex(tappedIdx)
                            return
                        }

                        let maxIdx = years.count - 1
                        let startIdx = min(max(0, Int(round(start))), maxIdx)
                        let totalDx = value.translation.width - anchorTx
                        let duration = startTime.map { value.time.timeIntervalSince($0) } ?? 1.0
                        let predictedTail = value.predictedEndTranslation.width - value.translation.width

                        // 快速横滑仅识别切换相邻 1 本；慢速精细拖动则直接停在手指停留刻度
                        let isFastSwipe = duration < 0.34
                            && (peakSpeed >= 360 || abs(predictedTail) >= 50)
                            && (abs(totalDx) >= 12 || abs(value.velocity.width) >= 160)

                        let targetIdx: Int
                        if isFastSwipe {
                            targetIdx = singleStepBookTarget(
                                startIndex: startIdx,
                                maxIndex: maxIdx,
                                velocityX: value.velocity.width,
                                translationX: totalDx
                            )
                        } else {
                            targetIdx = min(max(0, Int(round(rawAtRelease))), maxIdx)
                        }
                        onSelectYearIndex(targetIdx)
                    }
            )
            .onChange(of: isDraggingRuler) { _, dragging in
                if !dragging, dragStartProgress != nil {
                    dragStartProgress = nil
                    dragStartTranslationX = nil
                    dragStartTime = nil
                    peakVelocityX = 0
                    onSelectYearIndex(currentActiveIndex)
                }
            }
        }
        .frame(height: 38)
    }
}

// MARK: - 3D Year Book Card View
/// 单本 3D 硬壳年份相册：
/// 底层为内页纸张（翻开封面时露出），上层为纯色书封 + 左侧加深质感书脊 + 中部堆叠拍立得照片，沿左侧书脊轴线 3D 旋转翻开。
struct YearBookCardView: View {
    let year: Int
    let width: CGFloat
    let height: CGFloat
    let polaroidAssets: [PHAsset]
    let palette: YearBookSpinePalette
    var subtitle: String = ""
    let isCoverFlipped: Bool
    var onCustomizeTap: (() -> Void)? = nil

    private var spineWidth: CGFloat {
        width * 0.105
    }

    private var coverWidth: CGFloat {
        width - spineWidth
    }

    private var bookShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 4,
            bottomLeadingRadius: 4,
            bottomTrailingRadius: 16,
            topTrailingRadius: 16,
            style: .continuous
        )
    }

    var body: some View {
        ZStack {
            // 0. 独立底部投影层
            bookShape
                .fill(palette.spineColor)
                .shadow(color: Color(red: 0.04, green: 0.12, blue: 0.24).opacity(0.16), radius: 6, x: 2, y: 8)
                .shadow(color: Color(red: 0.04, green: 0.12, blue: 0.24).opacity(0.30), radius: 22, x: 8, y: 26)

            // 1. 扉页内页底层
            flyleafPageView
                .clipShape(bookShape)

            // 2. 封面 + 书脊（沿左侧书脊轴线立体翻开；过 -90° 后切换为纯色内衬面，不反转封面照片）
            TwoSidedFlipCover(
                angle: isCoverFlipped ? -118 : 0,
                spineColor: palette.spineColor,
                bookShape: bookShape,
                frontContent: {
                    ZStack {
                        HStack(spacing: 0) {
                            // 左侧高明度纯色加深书脊 + 左侧细竖条纹理
                            ZStack(alignment: .leading) {
                                palette.spineColor

                                PaperGrainOverlay()
                                    .opacity(0.65)

                                HStack(spacing: 0) {
                                    // 书脊最左侧深色包边竖条
                                    Rectangle()
                                        .fill(Color.black.opacity(0.18))
                                        .frame(width: 3.5)
                                    // 书脊左侧细竖条高光
                                    Rectangle()
                                        .fill(Color.white.opacity(0.24))
                                        .frame(width: 1.2)
                                    Spacer()
                                    // 书脊与封面交界细压痕线
                                    Rectangle()
                                        .fill(Color.black.opacity(0.10))
                                        .frame(width: 0.75)
                                }
                            }
                            .frame(width: spineWidth)

                            // 右侧高明度纯色书封 + 上方年份标题 + 中下部堆叠拍立得照片
                            ZStack {
                                palette.color

                                // 极淡的纸张/布纹颗粒质感
                                PaperGrainOverlay()
                                    .opacity(0.65)

                                // 书封与书脊交接处极细亮线，勾勒硬壳翻折质感
                                HStack(spacing: 0) {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.28))
                                        .frame(width: 0.85)
                                    Rectangle()
                                        .fill(Color.black.opacity(0.05))
                                        .frame(width: 0.5)
                                    Spacer()
                                }

                                VStack(spacing: 0) {
                                    // 上半部分年份与月份/照片统计信息
                                    VStack(spacing: 4) {
                                        Text(String(year))
                                            .font(.system(size: 36, weight: .bold, design: .serif))
                                            .foregroundColor(palette.coverInkColor)

                                        if !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                                .foregroundColor(palette.coverInkColor.opacity(0.78))
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.85)
                                        }
                                    }
                                    .padding(.top, height * 0.11)
                                    .padding(.horizontal, 14)

                                    Spacer(minLength: 10)

                                    // 中下部堆叠拍立得照片区
                                    polaroidStackView
                                        .padding(.bottom, height * 0.11)
                                }
                                .frame(width: coverWidth, height: height)
                            }
                            .frame(width: coverWidth, height: height)
                            .clipped()
                        }
                        .frame(width: width, height: height)
                        .clipShape(bookShape)
                        .drawingGroup()

                        // 自定义按钮放在 drawingGroup 外部，背景跟随书脊颜色，图标跟随书封高对比墨色
                        if let onCustomizeTap {
                            VStack {
                                HStack {
                                    Spacer()
                                    Button(action: onCustomizeTap) {
                                        Image(systemName: "paintbrush.fill")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(palette.coverInkColor)
                                            .frame(width: 34, height: 34)
                                            .background(Circle().fill(palette.spineColor))
                                    }
                                    .buttonStyle(.plain)
                                    .padding(12)
                                }
                                Spacer()
                            }
                            .frame(width: width, height: height)
                            .opacity(isCoverFlipped ? 0 : 1)
                        }
                    }
                }
            )
        }
        .frame(width: width, height: height)
    }

    // MARK: - 扉页内页（白纸四周缩进露出一圈硬壳封底配色，内含年代扉页与 12 月微缩栅格）
    private var flyleafPageView: some View {
        ZStack {
            // 外层封底硬壳（在白纸上下右三边露出书本主色，左侧为深一阶书脊）
            HStack(spacing: 0) {
                palette.spineColor
                    .frame(width: spineWidth * 0.65)
                palette.color
            }

            // 略微内缩的白纸内页块，边缘露出 5pt 书本颜色封底
            ZStack {
                Color(red: 0.98, green: 0.97, blue: 0.94)

                PaperGrainOverlay()
                    .opacity(0.45)

                // 右侧模拟书页叠层边缘
                HStack(spacing: 2) {
                    Rectangle()
                        .fill(Color.black.opacity(0.05))
                        .frame(width: 5)
                    Spacer()
                    Rectangle().fill(Color.black.opacity(0.06)).frame(width: 1)
                    Rectangle().fill(Color.black.opacity(0.04)).frame(width: 1)
                    Rectangle().fill(Color.black.opacity(0.08)).frame(width: 2)
                }
                .padding(.vertical, 6)
                .padding(.trailing, 3)

                // 居中扉页排版框
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(red: 0.03, green: 0.13, blue: 0.26).opacity(0.10), lineWidth: 0.75)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 18)

                VStack(spacing: 14) {
                    Text(String(year))
                        .font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundColor(Color(red: 0.03, green: 0.13, blue: 0.26))

                    Rectangle()
                        .fill(palette.spineColor.opacity(0.65))
                        .frame(width: 28, height: 1.5)

                    // 微缩 4×3 月份格栅图标，呼应翻开后的月历页
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(18), spacing: 6), count: 4),
                        spacing: 6
                    ) {
                        ForEach(0..<12, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(palette.spineColor.opacity(0.24))
                                .frame(width: 18, height: 18)
                        }
                    }
                    .padding(.vertical, 4)

                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Color(red: 0.34, green: 0.45, blue: 0.60))
                    }
                }
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 2,
                    bottomLeadingRadius: 2,
                    bottomTrailingRadius: 12,
                    topTrailingRadius: 12,
                    style: .continuous
                )
            )
            .padding(.top, 5)
            .padding(.bottom, 5)
            .padding(.trailing, 5)
            .padding(.leading, spineWidth * 0.45)
        }
    }

    // MARK: - 堆叠拍立得照片组合
    @ViewBuilder
    private var polaroidStackView: some View {
        let photoSize = coverWidth * 0.54
        if polaroidAssets.isEmpty {
            PolaroidFrameCard(asset: nil, fallbackColor: palette.spineColor, photoSize: photoSize)
                .rotationEffect(.degrees(-3))
        } else {
            ZStack {
                if polaroidAssets.count >= 3 {
                    PolaroidFrameCard(asset: polaroidAssets[2], fallbackColor: palette.spineColor, photoSize: photoSize)
                        .scaleEffect(0.92)
                        .rotationEffect(.degrees(10))
                        .offset(x: photoSize * 0.16, y: photoSize * 0.06)
                }

                if polaroidAssets.count >= 2 {
                    PolaroidFrameCard(asset: polaroidAssets[1], fallbackColor: palette.spineColor, photoSize: photoSize)
                        .scaleEffect(0.95)
                        .rotationEffect(.degrees(-10))
                        .offset(x: -photoSize * 0.16, y: -photoSize * 0.08)
                }

                PolaroidFrameCard(asset: polaroidAssets[0], fallbackColor: palette.spineColor, photoSize: photoSize)
                    .rotationEffect(.degrees(2))
                    .offset(y: photoSize * 0.05)
            }
        }
    }
}

// MARK: - 单张拍立得卡片
private struct PolaroidFrameCard: View {
    let asset: PHAsset?
    let fallbackColor: Color
    let photoSize: CGFloat

    private var framePadding: CGFloat {
        max(5, photoSize * 0.06)
    }

    private var bottomChin: CGFloat {
        max(14, photoSize * 0.17)
    }

    var body: some View {
        VStack(spacing: 0) {
            BookCoverImage(asset: asset, fallbackColor: fallbackColor.opacity(0.75))
                .frame(width: photoSize, height: photoSize)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
        }
        .padding(.top, framePadding)
        .padding(.horizontal, framePadding)
        .padding(.bottom, bottomChin)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(red: 0.99, green: 0.99, blue: 0.98))
                // 投影仅加在最外层白色相纸底板上，照片本身保持平整贴合无投影
                .shadow(color: Color.black.opacity(0.22), radius: 7, x: 1, y: 4)
        )
    }
}

// MARK: - Two-Sided 3D Flip Cover
/// 利用 Animatable 逐帧检测翻页角度：
/// 当旋转超过 -90° 时无缝切换为纯色硬壳内衬面，避免出现正面封底镜像反转。
private struct TwoSidedFlipCover<Front: View>: View, Animatable {
    var angle: Double
    let spineColor: Color
    let bookShape: UnevenRoundedRectangle
    @ViewBuilder let frontContent: () -> Front

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let isBackVisible = angle < -90.0

        ZStack {
            frontContent()
                .opacity(isBackVisible ? 0 : 1)

            bookShape
                .fill(spineColor)
                .overlay {
                    PaperGrainOverlay()
                        .opacity(0.65)
                        .clipShape(bookShape)
                }
                .overlay(
                    bookShape
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                )
                .opacity(isBackVisible ? 1 : 0)
        }
        .rotation3DEffect(
            .degrees(angle),
            axis: (x: 0, y: 1, z: 0),
            anchor: .leading,
            perspective: 0.32
        )
    }
}

// MARK: - 极淡纸质颗粒杂质平铺层
/// 运行期仅生成一次 128×128 可无缝平铺的微弱杂点纹理，随封面一起烘焙进 Metal 缓存，无额外滑动开销。
private struct PaperGrainOverlay: View {
    private static let grainTile: UIImage? = {
        let size = 128
        let bytesPerPixel = 4
        let byteCount = size * size * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: byteCount)

        // 确定性伪随机生成极细腻棉纸纤维颗粒子
        var state: UInt64 = 0x5EED_C0DE_2026
        for i in stride(from: 0, to: byteCount, by: 4) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let sample = UInt8((state >> 32) & 0xFF)
            if sample < 72 {
                // 极淡暖暗点
                pixels[i]     = 20
                pixels[i + 1] = 20
                pixels[i + 2] = 24
                pixels[i + 3] = 8 + (sample % 8)
            } else if sample > 192 {
                // 极淡亮纤维点
                pixels[i]     = 255
                pixels[i + 1] = 255
                pixels[i + 2] = 252
                pixels[i + 3] = 10 + (sample % 10)
            }
            // 其余像素保持全透明，维持干净透亮感
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: size * bytesPerPixel,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 2.0, orientation: .up)
    }()

    var body: some View {
        if let tile = Self.grainTile {
            Image(uiImage: tile)
                .resizable(resizingMode: .tile)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Book Cover Image Loader
private struct BookCoverImage: View {
    let asset: PHAsset?
    let fallbackColor: Color
    @State private var image: UIImage?

    private static let coverCache = NSCache<NSString, UIImage>()

    var body: some View {
        let cachedImage = asset.flatMap { Self.coverCache.object(forKey: $0.localIdentifier as NSString) }
        let displayImage = image ?? cachedImage

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackColor
            }
        }
        .task(id: asset?.localIdentifier) {
            guard let asset else {
                image = nil
                return
            }
            let cacheKey = asset.localIdentifier as NSString
            if let cached = Self.coverCache.object(forKey: cacheKey) {
                self.image = cached
                return
            }
#if DEBUG
            if let preview = PreviewAssetLoader.image(named: asset.localIdentifier) {
                Self.coverCache.setObject(preview, forKey: cacheKey)
                self.image = preview
                return
            }
#endif
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 480, height: 680),
                contentMode: .aspectFill,
                options: options
            ) { img, _ in
                if let img {
                    Self.coverCache.setObject(img, forKey: cacheKey)
                    self.image = img
                }
            }
        }
    }
}

// MARK: - iOS 26 全屏侧滑返回抑制器（保留左侧边缘侧滑返回，禁止中间横滑误退页面）
private struct ShelfInteractivePopConfigurator: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> PopConfiguratorController {
        PopConfiguratorController()
    }

    func updateUIViewController(_ uiViewController: PopConfiguratorController, context: Context) {
        uiViewController.disableContentPop()
    }

    final class PopConfiguratorController: UIViewController {
        private weak var trackedNavigationController: UINavigationController?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isHidden = true
            view.isUserInteractionEnabled = false
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            disableContentPop()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            disableContentPop()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            disableContentPop()
            DispatchQueue.main.async { [weak self] in
                self?.disableContentPop()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            restoreContentPop()
        }

        func disableContentPop() {
            guard let nav = findNavigationController() else { return }
            trackedNavigationController = nav
            nav.interactivePopGestureRecognizer?.isEnabled = true
            if #available(iOS 26.0, *) {
                nav.interactiveContentPopGestureRecognizer?.isEnabled = false
            }
        }

        private func restoreContentPop() {
            guard let nav = trackedNavigationController ?? findNavigationController() else { return }
            if #available(iOS 26.0, *) {
                nav.interactiveContentPopGestureRecognizer?.isEnabled = true
            }
        }

        private func findNavigationController() -> UINavigationController? {
            if let nav = navigationController {
                return nav
            }
            var responder: UIResponder? = view
            while let next = responder?.next {
                if let nav = next as? UINavigationController {
                    return nav
                }
                responder = next
            }
            return nil
        }
    }
}
