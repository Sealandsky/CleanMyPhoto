import SwiftUI
import UIKit

// MARK: - WelcomePage 欢迎页面
struct WelcomePage: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hasShownWelcome") private var hasShownWelcome: Bool = false
    @AppStorage("hasShownMembership") private var hasShownMembership: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // MARK: 上方 - 3D 立体惯性环绕动效（更靠上，超出屏幕两端）
            OrbitingPhotoCardsView()
                .frame(height: 340)
                .frame(maxWidth: .infinity)

            Spacer(minLength: 12)

            // MARK: 下方 - Welcome 页面内容
            VStack(spacing: 20) {
                // 应用图标容器
                ZStack {
                    Image("WelcomeIcon")
                        .resizable()
                        .frame(width: 68, height: 68)
                        .cornerRadius(19)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(.black, lineWidth: 0.5)
                                .padding(-1.5)
                                .opacity(0.25)
                        )
                        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 4)
                }

                // 欢迎文字
                VStack(spacing: 8) {
                    Text(String(localized: "Welcome to Photato"))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .foregroundColor(.primary)

                    Text(String(localized: "Maximize Your Photo Storage", defaultValue: "轻松整理照片"))
                        .font(.system(.title, design: .rounded).weight(.semibold))
                        .frame(maxWidth: 280)
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }

            Spacer(minLength: 20)

            // MARK: 底部继续按钮（原生 Liquid Glass 全圆角胶囊风格，点击延续原 WelcomePage 逻辑：进入付费墙/主页）
            LiquidGlassCapsuleButton {
                hasShownWelcome = true
                dismiss()
            } label: {
                Text(String(localized: "Continue"))
            }
            .frame(maxWidth: 320)
            .padding(.horizontal, 48)
            .padding(.bottom, 24)
        }
        .background(Color(UIColor.systemBackground).ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - 环绕卡片数据模型（4:3 照片卡片）
struct OrbitCardItem: Identifiable {
    let id: String
    var imageName: String?
    var uiImage: UIImage?
    var systemIcon: String?
    var placeholderColors: [Color]?
    var tag: String?

    init(
        id: String = UUID().uuidString,
        imageName: String? = nil,
        uiImage: UIImage? = nil,
        systemIcon: String? = nil,
        placeholderColors: [Color]? = nil,
        tag: String? = nil
    ) {
        self.id = id
        self.imageName = imageName
        self.uiImage = uiImage
        self.systemIcon = systemIcon
        self.placeholderColors = placeholderColors
        self.tag = tag
    }
}

// MARK: - 3D 惯性立体环绕动效组件
struct OrbitingPhotoCardsView: View {
    // 尺寸与轨道参数
    var cardWidth: CGFloat = 124               // 卡片宽度（4:3 比例，高度 93）
    var cardHeight: CGFloat { cardWidth * 3 / 4 }
    var cornerRadius: CGFloat = 16             // 圆角大小

    var radiusX: CGFloat = min(360, max(215, ScreenSizeHelper.screenSize.width * 0.52)) // 椭圆长轴半径（根据屏幕宽度自适应，超出屏幕两端）
    var radiusY: CGFloat = 72                  // 椭圆短轴半径
    var tiltAngle: Double = -15                // 空间倾斜角（向右下倾斜）
    var autoRotate: Bool = true                // 静止时是否自动慢速巡航
    var onSelectCard: ((OrbitCardItem) -> Void)?

    // 预设 8 张示例卡片（适中明度、高饱和度饱满渐变）
    var items: [OrbitCardItem] = [
        .init(
            imageName: "photo_sample_1",
            systemIcon: "mountain.2.fill",
            placeholderColors: [Color(hue: 0.56, saturation: 0.78, brightness: 0.90), Color(hue: 0.62, saturation: 0.85, brightness: 0.76)],
            tag: "Nature"
        ),
        .init(
            imageName: "photo_sample_2",
            systemIcon: "sunset.fill",
            placeholderColors: [Color(hue: 0.04, saturation: 0.80, brightness: 0.92), Color(hue: 0.93, saturation: 0.84, brightness: 0.78)],
            tag: "Sunset"
        ),
        .init(
            imageName: "photo_sample_3",
            systemIcon: "person.crop.rectangle.fill",
            placeholderColors: [Color(hue: 0.88, saturation: 0.68, brightness: 0.90), Color(hue: 0.77, saturation: 0.78, brightness: 0.76)],
            tag: "Portrait"
        ),
        .init(
            imageName: "photo_sample_4",
            systemIcon: "leaf.fill",
            placeholderColors: [Color(hue: 0.40, saturation: 0.74, brightness: 0.86), Color(hue: 0.45, saturation: 0.84, brightness: 0.68)],
            tag: "Forest"
        ),
        .init(
            imageName: "photo_sample_5",
            systemIcon: "water.waves",
            placeholderColors: [Color(hue: 0.51, saturation: 0.78, brightness: 0.90), Color(hue: 0.57, saturation: 0.86, brightness: 0.74)],
            tag: "Ocean"
        ),
        .init(
            imageName: "photo_sample_6",
            systemIcon: "sparkles",
            placeholderColors: [Color(hue: 0.13, saturation: 0.82, brightness: 0.92), Color(hue: 0.07, saturation: 0.88, brightness: 0.80)],
            tag: "Urban"
        ),
        .init(
            imageName: "photo_sample_7",
            systemIcon: "camera.macro",
            placeholderColors: [Color(hue: 0.90, saturation: 0.78, brightness: 0.88), Color(hue: 0.82, saturation: 0.85, brightness: 0.72)],
            tag: "Macro"
        ),
        .init(
            imageName: "photo_sample_8",
            systemIcon: "moon.stars.fill",
            placeholderColors: [Color(hue: 0.69, saturation: 0.72, brightness: 0.84), Color(hue: 0.74, saturation: 0.82, brightness: 0.68)],
            tag: "Night"
        )
    ]

    // 物理与手势状态
    @State private var rotationAngle: Double = 0
    @State private var angularVelocity: Double = 0
    @State private var isDragging: Bool = false

    @State private var lastDragLocationX: CGFloat = 0
    @State private var lastDragTime: Date = Date()
    @State private var instantVelocity: Double = 0

    init(
        cardWidth: CGFloat = 124,
        cornerRadius: CGFloat = 16,
        radiusX: CGFloat = 215,
        radiusY: CGFloat = 72,
        tiltAngle: Double = -15,
        autoRotate: Bool = true,
        items: [OrbitCardItem]? = nil,
        onSelectCard: ((OrbitCardItem) -> Void)? = nil
    ) {
        self.cardWidth = cardWidth
        self.cornerRadius = cornerRadius
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.tiltAngle = tiltAngle
        self.autoRotate = autoRotate
        if let customItems = items {
            self.items = customItems
        }
        self.onSelectCard = onSelectCard
    }

    var body: some View {
        ZStack {
            // 背景柔和流体彩带
            FluidRainbowBackground()
                .frame(width: 840, height: 420)
                .blur(radius: 28)
                .opacity(0.65)

            // 环绕的 4:3 圆角矩形照片卡片群
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let baseAngle = Double(index) / Double(items.count) * 360
                let totalAngle = (baseAngle + rotationAngle).truncatingRemainder(dividingBy: 360)

                OrbitCardItemView(
                    item: item,
                    angle: totalAngle,
                    radiusX: radiusX,
                    radiusY: radiusY,
                    tiltAngle: tiltAngle,
                    cardWidth: cardWidth,
                    cardHeight: cardHeight,
                    cornerRadius: cornerRadius
                )
                .onTapGesture {
                    onSelectCard?(item)
                }
            }
        }
        .frame(height: 340)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(dragGesture)
        // 物理滑行循环（支持离手速度甩动与无缝抓停）
        .task(id: isDragging) {
            guard !isDragging else { return }
            var lastTick = Date()

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 16_666_667) // ~60fps
                let now = Date()
                let dt = min(now.timeIntervalSince(lastTick), 0.05)
                lastTick = now

                if abs(angularVelocity) > 1.5 {
                    // 惯性滑行动量衰减
                    rotationAngle += angularVelocity * dt
                    angularVelocity *= pow(0.92, dt * 60)
                } else {
                    // 静止后优雅自转
                    angularVelocity = 0
                    if autoRotate {
                        rotationAngle += 9.0 * dt // 9度/秒 慢速巡航
                    }
                }
            }
        }
    }

    // MARK: - 手势物理捕捉
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let now = Date()
                if !isDragging {
                    isDragging = true
                    angularVelocity = 0 // 手指按下一瞬间立即抓停，杜绝跳变
                    lastDragLocationX = value.location.x
                    lastDragTime = now
                    instantVelocity = 0
                } else {
                    let dx = value.location.x - lastDragLocationX
                    let dt = max(now.timeIntervalSince(lastDragTime), 0.001)

                    // 前排卡片（靠近用户一侧）：向右滑动使卡片向右位移
                    let deltaAngle = -Double(dx) * 0.38
                    rotationAngle += deltaAngle

                    let currentV = deltaAngle / dt
                    instantVelocity = instantVelocity * 0.3 + currentV * 0.7

                    lastDragLocationX = value.location.x
                    lastDragTime = now
                }
            }
            .onEnded { _ in
                isDragging = false
                if Date().timeIntervalSince(lastDragTime) > 0.12 {
                    angularVelocity = 0
                } else {
                    let maxSpeed: Double = 650
                    angularVelocity = max(-maxSpeed, min(maxSpeed, instantVelocity))
                }
            }
    }
}

// MARK: - 单个 4:3 照片卡片渲染
private struct OrbitCardItemView: View {
    let item: OrbitCardItem
    let angle: Double
    let radiusX: CGFloat
    let radiusY: CGFloat
    let tiltAngle: Double
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let rad = angle * .pi / 180
        // 1. 基础椭圆
        let x0 = radiusX * cos(rad)
        let y0 = radiusY * sin(rad)

        // 2. 倾斜矩阵旋转
        let tiltRad = tiltAngle * .pi / 180
        let screenX = x0 * cos(tiltRad) - y0 * sin(tiltRad)
        let screenY = x0 * sin(tiltRad) + y0 * cos(tiltRad)

        // 3. 深度计算（sin 为 1 时最靠前，-1 时最靠后）
        let depth = (sin(rad) + 1.0) / 2.0

        // 4. 景深参数映射
        let scale = 0.62 + depth * 0.50
        let opacity = 0.82 + depth * 0.18
        let shadowRadius = 5.0 + depth * 16.0
        let shadowY = 3.0 + depth * 10.0

        PhotoCardContentView(
            item: item,
            width: cardWidth,
            height: cardHeight,
            cornerRadius: cornerRadius
        )
        .scaleEffect(scale)
        .opacity(opacity)
        .shadow(color: .black.opacity(0.18 * depth + 0.06), radius: shadowRadius, x: 0, y: shadowY)
        .offset(x: screenX, y: screenY)
        .zIndex(depth)
    }
}

// MARK: - 4:3 圆角矩形照片内容组件
private struct PhotoCardContentView: View {
    let item: OrbitCardItem
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            if let uiImage = item.uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else if let imageName = item.imageName, let img = UIImage(named: imageName) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: item.placeholderColors ?? [Color.blue.opacity(0.7), Color.indigo.opacity(0.8)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    if let icon = item.systemIcon {
                        Image(systemName: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: width * 0.32, height: height * 0.32)
                            .foregroundColor(.white.opacity(0.92))
                    }
                }
            }

            // 玻璃反光涂层
            LinearGradient(
                colors: [Color.white.opacity(0.22), Color.clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.85), lineWidth: 0)
        )
    }
}

// MARK: - 背景柔和流体彩带
private struct FluidRainbowBackground: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height

            var path1 = Path()
            path1.move(to: CGPoint(x: 0, y: h * 0.3))
            path1.addCurve(
                to: CGPoint(x: w, y: h * 0.7),
                control1: CGPoint(x: w * 0.3, y: -h * 0.2),
                control2: CGPoint(x: w * 0.7, y: h * 1.2)
            )
            context.stroke(path1, with: .color(.pink.opacity(0.40)), lineWidth: 45)

            var path2 = Path()
            path2.move(to: CGPoint(x: 0, y: h * 0.6))
            path2.addCurve(
                to: CGPoint(x: w, y: h * 0.4),
                control1: CGPoint(x: w * 0.4, y: h * 1.1),
                control2: CGPoint(x: w * 0.6, y: -h * 0.1)
            )
            context.stroke(path2, with: .color(.cyan.opacity(0.38)), lineWidth: 40)

            var path3 = Path()
            path3.move(to: CGPoint(x: w * 0.2, y: h * 0.5))
            path3.addCurve(
                to: CGPoint(x: w * 0.8, y: h * 0.5),
                control1: CGPoint(x: w * 0.4, y: h * 0.2),
                control2: CGPoint(x: w * 0.6, y: h * 0.8)
            )
            context.stroke(path3, with: .color(.yellow.opacity(0.32)), lineWidth: 35)
        }
    }
}

#Preview {
    WelcomePage()
}
