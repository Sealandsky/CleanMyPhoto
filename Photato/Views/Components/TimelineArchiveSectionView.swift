import SwiftUI

// MARK: - Timeline Archive Section View
/// 「年度相册」首页主推横幅入口：
/// 1. 分区标题行：左侧「年度相册」，右侧主题色箭头（整行点击可直达 3D 年度相册书架）；
/// 2. 极简无描边横幅卡片（圆角 22pt，柔和投影）：
///    - 极浅蓝到纯白渐变底板；
///    - 左侧：最多 3 本错落斜靠的迷你 3D 年度相册（含书脊质感、年份字样与几何图形占位拍立得）；
///    - 右侧：垂直居中的大字号年份跨度标题（如 `2022 – 2026`）与年度相册册数副标题「X 本年度相册」。
struct TimelineArchiveSectionView: View {
    @ObservedObject var manager: TimelineArchiveManager
    var onMonthSelect: (TimelineMonthItem) -> Void
    var onViewAllYears: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader

            if manager.availableYears.isEmpty && !manager.hasLoadedOnce {
                skeletonBanner
            } else if manager.availableYears.isEmpty {
                emptyBanner
            } else {
                yearBooksBannerCard
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .task {
            if !manager.hasLoadedOnce {
                await manager.loadTimeline()
            } else {
                await manager.refreshIfLibraryChanged()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && manager.hasLoadedOnce {
                Task { await manager.refreshIfLibraryChanged() }
            }
        }
    }

    // MARK: - 1. 分区标题行
    private var sectionHeader: some View {
        Button {
            onViewAllYears?()
        } label: {
            HStack(alignment: .center, spacing: 4) {
                Text(String(localized: "Annual Albums"))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundColor(.primary)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(.accentColor)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: - 2. 年度相册大横幅卡
    private var yearBooksBannerCard: some View {
        let activeYears = manager.availableYears
        let previewYears = Array(activeYears.prefix(3))
        let bookCount = activeYears.count
        let yearSpanTitle: String = {
            guard let maxYear = activeYears.max(), let minYear = activeYears.min() else {
                return String(localized: "Annual Albums")
            }
            return minYear == maxYear ? String(maxYear) : "\(minYear) – \(maxYear)"
        }()

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onViewAllYears?()
        } label: {
            HStack(alignment: .center, spacing: 14) {
                // 左侧：错落叠放的 1~3 本迷你 3D 年度相册
                miniBooksCluster(years: previewYears)
                    .frame(width: 132, height: 112)

                // 右侧：垂直居中的年份跨度标题 + 年度相册数量
                VStack(alignment: .leading, spacing: 6) {
                    Text(yearSpanTitle)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0x07 / 255.0, green: 0x21 / 255.0, blue: 0x42 / 255.0))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(String(localized: "\(bookCount) Annual Albums"))
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundColor(Color(red: 0x56 / 255.0, green: 0x73 / 255.0, blue: 0x9A / 255.0))
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.28), value: bookCount)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 136)
            .background(
                LinearGradient(
                    stops: [
                        Gradient.Stop(color: Color(red: 0.82, green: 0.89, blue: 0.98), location: 0.00),
                        Gradient.Stop(color: Color.white, location: 1.00),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07), radius: 14, x: 0, y: 6)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    // MARK: - 左侧错落迷你 3D 年册堆叠
    @ViewBuilder
    private func miniBooksCluster(years: [Int]) -> some View {
        ZStack {
            if years.count >= 3 {
                MiniYearBookPreview(
                    year: years[2],
                    palette: manager.yearBookSpinePalette(for: years[2])
                )
                .scaleEffect(0.84)
                .rotationEffect(.degrees(11))
                .offset(x: 24, y: 4)
            }

            if years.count >= 2 {
                MiniYearBookPreview(
                    year: years[1],
                    palette: manager.yearBookSpinePalette(for: years[1])
                )
                .scaleEffect(0.90)
                .rotationEffect(.degrees(-10))
                .offset(x: -22, y: 2)
            }

            if let firstYear = years.first {
                MiniYearBookPreview(
                    year: firstYear,
                    palette: manager.yearBookSpinePalette(for: firstYear)
                )
                .rotationEffect(.degrees(-1.5))
                .offset(x: years.count == 1 ? 0 : 1, y: -2)
            }
        }
    }

    // MARK: - 骨架屏与空状态
    private var skeletonBanner: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color.cardBackground)
            .frame(height: 136)
            .shimmering(cornerRadius: 22)
            .padding(.horizontal, 16)
    }

    private var emptyBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "book.closed")
                .font(.system(size: 20, design: .rounded))
                .foregroundColor(.secondary)
            Text(String(localized: "No photos yet"))
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 104)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.cardBackground)
        )
        .padding(.horizontal, 16)
    }
}

// MARK: - Mini Year Book Preview
/// 首页入口卡中使用的精简版 3D 年份手账本缩略组件（纯矢量形状占位，零照片读取开销）
private struct MiniYearBookPreview: View {
    let year: Int
    let palette: YearBookSpinePalette

    private let bookWidth: CGFloat = 66
    private let bookHeight: CGFloat = 94
    private var spineWidth: CGFloat { 7.5 }

    private var bookShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 2.5,
            bottomLeadingRadius: 2.5,
            bottomTrailingRadius: 7,
            topTrailingRadius: 7,
            style: .continuous
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            // 左侧迷你书脊
            ZStack(alignment: .leading) {
                palette.spineColor
                HStack(spacing: 0) {
                    Rectangle().fill(Color.black.opacity(0.18)).frame(width: 2)
                    Rectangle().fill(Color.white.opacity(0.24)).frame(width: 0.75)
                    Spacer()
                }
            }
            .frame(width: spineWidth)

            // 右侧封面 + 年份 + 形状占位拍立得
            ZStack {
                palette.color

                HStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(0.26)).frame(width: 0.6)
                    Spacer()
                }

                VStack(spacing: 5) {
                    Text(String(year))
                        .font(.system(size: 12, weight: .bold, design: .serif))
                        .foregroundColor(palette.coverInkColor)

                    // 迷你拍立得形状占位框（风景剪影几何图形）
                    VStack(spacing: 0) {
                        ZStack(alignment: .bottom) {
                            palette.spineColor.opacity(0.22)

                            // 太阳圆点 + 远近山丘形状占位
                            Circle()
                                .fill(palette.spineColor.opacity(0.55))
                                .frame(width: 6, height: 6)
                                .offset(x: 6, y: -15)

                            Path { path in
                                path.move(to: CGPoint(x: 0, y: 28))
                                path.addLine(to: CGPoint(x: 0, y: 18))
                                path.addLine(to: CGPoint(x: 10, y: 11))
                                path.addLine(to: CGPoint(x: 18, y: 19))
                                path.addLine(to: CGPoint(x: 24, y: 14))
                                path.addLine(to: CGPoint(x: 28, y: 18))
                                path.addLine(to: CGPoint(x: 28, y: 28))
                                path.closeSubpath()
                            }
                            .fill(palette.spineColor.opacity(0.65))
                        }
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 1, style: .continuous))
                    }
                    .padding(.top, 2.5)
                    .padding(.horizontal, 2.5)
                    .padding(.bottom, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color(red: 0.99, green: 0.99, blue: 0.98))
                            .shadow(color: Color.black.opacity(0.18), radius: 2.5, x: 0.5, y: 1.5)
                    )
                    .rotationEffect(.degrees(3))
                }
            }
            .frame(width: bookWidth - spineWidth)
        }
        .frame(width: bookWidth, height: bookHeight)
        .clipShape(bookShape)
        .shadow(color: Color(red: 0.04, green: 0.12, blue: 0.24).opacity(0.22), radius: 7, x: 2, y: 6)
    }
}
