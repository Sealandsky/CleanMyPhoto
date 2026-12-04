import SwiftUI
import Photos

// MARK: - 分类配色与图标扩展
extension OrganizeCategory {
    /// 活力年轻时尚色系（对标苹果健康与现代数据仪表盘审美）
    var themeColor: Color {
        switch self {
        case .similar:
            // 热情暖珊瑚橙
            return Color(red: 1.0, green: 0.36, blue: 0.22)
        case .duplicates:
            // 翡翠薄荷绿
            return Color(red: 0.08, green: 0.74, blue: 0.44)
        case .largeFiles:
            // 亮天蓝
            return Color(red: 0.0, green: 0.54, blue: 1.0)
        case .largeVideos:
            // 极光靛蓝
            return Color(red: 0.35, green: 0.38, blue: 0.96)
        case .screenRecordings:
            // 录制绯红
            return Color(red: 0.94, green: 0.26, blue: 0.34)
        case .blurry:
            // 暖金琥珀色
            return Color(red: 1.0, green: 0.64, blue: 0.0)
        case .poorFace:
            // 魅惑紫罗兰
            return Color(red: 0.62, green: 0.35, blue: 0.96)
        case .lowQuality:
            // 蜜柑橙红
            return Color(red: 1.0, green: 0.48, blue: 0.16)
        case .qrCodes:
            // 湖水青绿
            return Color(red: 0.04, green: 0.70, blue: 0.78)
        case .documents:
            // 莓果品红
            return Color(red: 0.92, green: 0.30, blue: 0.54)
        case .screenshots:
            // 电气青绿
            return Color(red: 0.04, green: 0.72, blue: 0.82)
        }
    }

    /// 高权重实心图标
    var filledIcon: String {
        switch self {
        case .similar:
            return "photo.stack.fill"
        case .duplicates:
            return "doc.on.doc.fill"
        case .largeFiles:
            return "externaldrive.fill"
        case .largeVideos:
            return "video.fill"
        case .screenRecordings:
            return "record.circle.fill"
        case .blurry:
            return "water.waves"
        case .poorFace:
            return "face.dashed"
        case .lowQuality:
            return "exclamationmark.triangle.fill"
        case .qrCodes:
            return "qrcode"
        case .documents:
            return "doc.text.fill"
        case .screenshots:
            return "camera.viewfinder"
        }
    }

    /// 单位与辅助说明文案
    var unitDescription: String {
        switch self {
        case .similar, .duplicates, .largeFiles, .blurry, .poorFace, .lowQuality, .qrCodes, .documents:
            return String(localized: "photos")
        case .screenshots:
            return String(localized: "screenshots")
        case .largeVideos, .screenRecordings:
            return String(localized: "videos")
        }
    }

}

// MARK: - 共享卡片底板
struct OrganizeCardBackground: View {
    var cornerRadius: CGFloat = 18

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.cardBackground)
            .shadow(
                color: Color.black.opacity(0.045),
                radius: 7,
                x: 0,
                y: 2
            )
    }
}

// MARK: - 按压弹性按钮样式 (App Store 风格微触感)
struct CardPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

// MARK: - 共享左上角大图标 + 空行间距 + 标题 + 数据块
private struct OrganizeCardInfoStack: View {
    private enum Layout {
        static let iconSize: CGFloat = 32
        static let iconBottomSpacing: CGFloat = 12
    }

    let category: OrganizeCategory
    let count: Int
    let totalSizeBytes: Int64?
    let isLoading: Bool
    let isPending: Bool
    var showCleanBadge: Bool = true

    private var themeColor: Color {
        category.themeColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(themeColor.opacity(0.12))
                    .frame(width: Layout.iconSize, height: Layout.iconSize)

                Image(systemName: category.filledIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(themeColor)
            }

            Spacer()
                .frame(height: Layout.iconBottomSpacing)

            VStack(alignment: .leading, spacing: 3) {
                Text(category.localizedText)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                OrganizeCardStatusRow(
                    category: category,
                    count: count,
                    totalSizeBytes: totalSizeBytes,
                    isLoading: isLoading,
                    isPending: isPending,
                    showCleanBadge: showCleanBadge
                )
            }
        }
    }
}

// MARK: - 共享数字与体积状态行（大小卡片完全统一排版与字号）
private struct OrganizeCardStatusRow: View {
    let category: OrganizeCategory
    let count: Int
    let totalSizeBytes: Int64?
    let isLoading: Bool
    let isPending: Bool
    var showCleanBadge: Bool = true

    private var summaryLineText: String {
        let unit = category.unitDescription
        let startsWithCJK = unit.first?.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) == true
        let countText = "\(count.formatted())\(startsWithCJK ? "" : " ")\(unit)"
        if count > 0, let totalSizeBytes, totalSizeBytes > 0 {
            return "\(countText) · \(ByteFormatter.format(totalSizeBytes))"
        }
        return countText
    }

    var body: some View {
        if isPending {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(.secondaryLabel))

                Text(String(localized: "Pending Scan"))
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundColor(Color(.secondaryLabel))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.05))
            )
            .frame(height: 22, alignment: .leading)
        } else if isLoading && count == 0 {
            HStack(alignment: .center, spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .tint(category.themeColor)

                Text(String(localized: "Analyzing..."))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Color(.secondaryLabel))
                    .lineLimit(1)
            }
            .frame(height: 22, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 6) {
                Text(summaryLineText)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Color(.secondaryLabel))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .contentTransition(.numericText())

                if count == 0 && showCleanBadge {
                    Spacer(minLength: 4)
                    Text(String(localized: "Clean"))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundColor(.green)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.green.opacity(0.1), in: Capsule())
                }
            }
            .frame(height: 22, alignment: .leading)
        }
    }
}

// MARK: - 英雄视觉卡片（相似照片 / 重复照片：弱化标题 + 右上角分类图标 + 左对齐数字体积 + 下方倾斜照片拼贴）
struct OrganizeHeroCard: View {
    let category: OrganizeCategory
    let count: Int
    let totalSizeBytes: Int64?
    let isLoading: Bool
    let isPending: Bool
    let previewIdentifiers: [String]
    let action: () -> Void

    @State private var previewAssets: [PHAsset] = []

    private var isClean: Bool {
        !isPending && !(isLoading && count == 0) && count == 0
    }

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }) {
            VStack(alignment: .leading, spacing: 0) {
                OrganizeCardInfoStack(
                    category: category,
                    count: count,
                    totalSizeBytes: totalSizeBytes,
                    isLoading: isLoading,
                    isPending: isPending,
                    showCleanBadge: true
                )
                .padding(.horizontal, 13)
                .padding(.top, 13)

                Spacer(minLength: 6)

                HeroPhotoCollageView(
                    category: category,
                    assets: previewAssets,
                    isClean: isClean
                )
                .frame(width: 158, height: 86)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .background(OrganizeCardBackground(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(CardPressButtonStyle())
        .task(id: previewIdentifiers) {
            loadPreviewAssets()
        }
    }

    private func loadPreviewAssets() {
        guard !previewIdentifiers.isEmpty else {
            previewAssets = []
            return
        }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: previewIdentifiers, options: nil)
        var assetMap: [String: PHAsset] = [:]
        fetchResult.enumerateObjects { asset, _, _ in
            assetMap[asset.localIdentifier] = asset
        }
        previewAssets = previewIdentifiers.compactMap { assetMap[$0] }
    }
}

private struct HeroPhotoCollageView: View {
    private struct CardSpec {
        let size: CGSize
        let x: CGFloat
        let y: CGFloat
        let angle: Double
        let zIndex: Double
    }

    let category: OrganizeCategory
    let assets: [PHAsset]
    let isClean: Bool

    private var cardCount: Int {
        assets.isEmpty ? 3 : min(assets.count, 3)
    }

    private var cardSpecs: [CardSpec] {
        switch cardCount {
        case 1:
            return [
                CardSpec(size: CGSize(width: 72, height: 94), x: 79, y: 54, angle: -5, zIndex: 1)
            ]
        case 2:
            return [
                CardSpec(size: CGSize(width: 66, height: 86), x: 56, y: 56, angle: -10, zIndex: 0),
                CardSpec(size: CGSize(width: 68, height: 90), x: 102, y: 53, angle: 8, zIndex: 1)
            ]
        default:
            let centerAngle = category == .similar ? -2.0 : 2.0
            return [
                CardSpec(size: CGSize(width: 60, height: 76), x: 38, y: 60, angle: -13, zIndex: 0),
                CardSpec(size: CGSize(width: 60, height: 78), x: 120, y: 59, angle: 12, zIndex: 1),
                CardSpec(size: CGSize(width: 68, height: 92), x: 79, y: 52, angle: centerAngle, zIndex: 2)
            ]
        }
    }

    var body: some View {
        ZStack {
            ForEach(0..<cardSpecs.count, id: \.self) { index in
                let spec = cardSpecs[index]
                collageCardContent(at: index)
                    .frame(width: spec.size.width - 4, height: spec.size.height - 4)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .padding(2)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .rotationEffect(.degrees(spec.angle))
                    .shadow(color: Color.black.opacity(0.24), radius: 9, x: 0, y: 5)
                    .position(x: spec.x, y: spec.y)
                    .zIndex(spec.zIndex)
            }
        }
    }

    @ViewBuilder
    private func collageCardContent(at index: Int) -> some View {
        if index < assets.count {
            AlbumStackCoverImage(
                asset: assets[index],
                targetSize: CGSize(width: 320, height: 420)
            )
        } else {
            ZStack {
                LinearGradient(
                    colors: placeholderGradientColors(at: index),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Image(systemName: placeholderSymbol(at: index))
                    .font(.system(size: index == 2 ? 17 : 14, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
            }
        }
    }

    private func placeholderGradientColors(at index: Int) -> [Color] {
        if category == .similar {
            switch index {
            case 0:
                return [Color(red: 1.0, green: 0.66, blue: 0.46), Color(red: 1.0, green: 0.42, blue: 0.32)]
            case 1:
                return [Color(red: 0.99, green: 0.76, blue: 0.44), Color(red: 0.96, green: 0.52, blue: 0.28)]
            default:
                return [Color(red: 0.38, green: 0.72, blue: 1.0), Color(red: 0.24, green: 0.52, blue: 0.96)]
            }
        } else {
            switch index {
            case 0:
                return [Color(red: 0.30, green: 0.84, blue: 0.64), Color(red: 0.08, green: 0.68, blue: 0.48)]
            case 1:
                return [Color(red: 0.34, green: 0.80, blue: 0.92), Color(red: 0.12, green: 0.62, blue: 0.82)]
            default:
                return [Color(red: 0.20, green: 0.78, blue: 0.56), Color(red: 0.06, green: 0.62, blue: 0.42)]
            }
        }
    }

    private func placeholderSymbol(at index: Int) -> String {
        if isClean && index == 2 { return "checkmark.seal.fill" }
        switch index {
        case 0: return "sun.max.fill"
        case 1: return "photo.fill"
        default: return category.filledIcon
        }
    }
}

// MARK: - 整理功能分类卡片（方案二：弱化标题左上 + 图标右上 + 小号数字左侧双对齐）
struct OrganizeMetricCard: View {
    let category: OrganizeCategory
    let count: Int
    let totalSizeBytes: Int64?
    let isLoading: Bool
    let isPending: Bool
    var showCleanBadge: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }) {
            OrganizeCardInfoStack(
                category: category,
                count: count,
                totalSizeBytes: totalSizeBytes,
                isLoading: isLoading,
                isPending: isPending,
                showCleanBadge: showCleanBadge
            )
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 116)
            .background(OrganizeCardBackground(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(CardPressButtonStyle())
    }
}

// MARK: - 废纸篓快捷入口卡片 (Trash Metric Card)
/// 在媒体类型网格中补齐第 4 项对称网格，直接联动已移入待删除的废片数
struct TrashMetricCard: View {
    let trashCount: Int
    let action: () -> Void

    private let themeColor = Color(red: 0.94, green: 0.28, blue: 0.28)

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }) {
            VStack(alignment: .leading, spacing: 0) {
                // 顶部标签行：弱化为次级说明
                HStack(spacing: 5) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(themeColor)
                        .frame(width: 16, height: 16, alignment: .leading)

                    Text(String(localized: "Trash"))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundColor(Color(.secondaryLabel))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if trashCount > 0 {
                        Circle()
                            .fill(themeColor)
                            .frame(width: 6, height: 6)
                    }
                }

                Spacer(minLength: 10)

                // 底部数据行：大数字 + 单位紧跟其后（底部基线对齐）
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(trashCount.formatted())")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundColor(trashCount > 0 ? themeColor : Color(.secondaryLabel))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())

                    Text(String(localized: "Pending Cleanup"))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundColor(Color(.secondaryLabel))
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 94)
            .background(cardBackground)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(CardPressButtonStyle())
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color.cardBackground)
            .shadow(
                color: Color.black.opacity(0.04),
                radius: 8,
                x: 0,
                y: 3
            )
    }
}
