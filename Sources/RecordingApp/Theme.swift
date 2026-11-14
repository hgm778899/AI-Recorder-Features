import SwiftUI

/// 3.0 设计系统：统一主题色 / 渐变 / 玻璃质感。
/// 主题色可在「设置」里切换，全局实时生效。
final class Theme: ObservableObject {
    static let shared = Theme()
    private static let key = "settings.themeAccent"
    /// 与 Widget / Watch 共享的 App Group 域，主题色需同步写入
    private static let suite = "group.com.nick.recordingapp"

    @Published var accentName: String {
        didSet {
            UserDefaults.standard.set(accentName, forKey: Self.key)
            UserDefaults(suiteName: Self.suite)?.set(accentName, forKey: Self.key)
        }
    }

    /// 是否浅色外观
    @Published var isLight: Bool {
        didSet { UserDefaults.standard.set(isLight, forKey: "settings.appearance") }
    }

    /// 外观切换遮罩（由 RootView 渲染）：用页面同色遮住系统级硬切，再淡出
    @Published var veilColor: Color = .clear
    @Published var veilOpacity: Double = 0
    private var isSwitchingAppearance = false

    /// 带「隐入底色」过渡的外观切换。
    ///
    /// `preferredColorScheme` 的系统级切换无法动画，直接改会「啪」地一下变白/变黑。
    /// 这里先淡入一层页面底色盖住切换瞬间，切换主题后再淡出，
    /// 观感接近系统设置里的深浅色切换。
    func switchAppearance(to light: Bool) {
        guard light != isLight, !isSwitchingAppearance else { return }
        isSwitchingAppearance = true

        veilColor = light
            ? Color(red: 0.965, green: 0.965, blue: 0.972)
            : Color(red: 0.055, green: 0.055, blue: 0.065)
        withAnimation(.easeIn(duration: 0.14)) { veilOpacity = 1 }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            withAnimation(.easeInOut(duration: 0.20)) { self.isLight = light }
            withAnimation(.easeOut(duration: 0.28)) { self.veilOpacity = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                self.isSwitchingAppearance = false
            }
        }
    }

    init() {
        accentName = UserDefaults.standard.string(forKey: Self.key) ?? "pink"
        isLight = UserDefaults.standard.integer(forKey: "settings.appearance") == 1

        // 开发调试：--theme <name> / --light / --dark 启动参数临时覆盖（不落盘）
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--theme"), i + 1 < args.count {
            let name = args[i + 1]
            if Self.palette.contains(where: { $0.name == name }) { accentName = name }
        }
        if args.contains("--light") { isLight = true }
        if args.contains("--dark") { isLight = false }
    }

    var accent: Color { Self.color(for: accentName) }
    var accent2: Color { Self.secondary(for: accentName) }

    /// 强调色渐变 —— un-slop：已改为同色实心（保留类型以兼容调用点）
    var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - 语义色（浅色自动反相，保持原有视觉层级）

    /// 主文字：深色模式白，浅色模式近黑。opacity 保留原有层级。
    static func text(_ opacity: Double = 1) -> Color {
        isLightFlag ? Color(red: 0.09, green: 0.09, blue: 0.11).opacity(opacity)
                    : Color.white.opacity(opacity)
    }

    /// 表面色（描边 / 填充 / 分隔线）：深色模式白，浅色模式黑。
    static func surface(_ opacity: Double) -> Color {
        isLightFlag ? Color.black.opacity(opacity * 0.85) : Color.white.opacity(opacity)
    }

    /// 次级图标色（浅色模式：中性灰；深色模式：淡白）
    ///
    /// 图标不应与正文同权重 —— 用接近正文但更淡的中性灰，
    /// 避免在浅色背景上出现"黑边"般的观感。
    static func icon(_ opacity: Double = 1) -> Color {
        isLightFlag ? Color(red: 0.45, green: 0.45, blue: 0.50).opacity(opacity)
                    : Color.white.opacity(0.62 * opacity)
    }

    /// 页面底色（un-slop：中性灰，不带色相）
    static var pageBackground: Color {
        isLightFlag ? Color(red: 0.965, green: 0.965, blue: 0.972)
                    : Color(red: 0.055, green: 0.055, blue: 0.065)
    }

    /// 卡片底色（实心，替代玻璃）
    static var card: Color {
        isLightFlag ? Color.white
                    : Color(red: 0.098, green: 0.098, blue: 0.112)
    }

    /// 卡片描边（发丝线）
    static var cardBorder: Color {
        isLightFlag ? Color.black.opacity(0.075)
                    : Color.white.opacity(0.09)
    }

    /// 控件描边（图标按钮 / 胶囊 / 小方块）
    ///
    /// 与 cardBorder 区分：控件描边略明显一点，但仍保持"发丝"级别。
    /// 浅色模式必须用低透明度黑色，否则在浅色卡片上会变成明显的黑边。
    static var hairline: Color {
        isLightFlag ? Color.black.opacity(0.10)
                    : Color.white.opacity(0.13)
    }

    /// 选中态描边（跟随强调色）
    static var accentHairline: Color {
        Theme.shared.accent.opacity(0.45)
    }

    /// 卡片圆角上限（un-slop：8~12，不再用 18~26）
    static let cardRadius: CGFloat = 10

    /// 元素间距基准
    static let gap: CGFloat = 12

    private static var isLightFlag: Bool {
        UserDefaults.standard.integer(forKey: "settings.appearance") == 1
    }

    /// 浅色外观（静态读取，供玻璃调色等非响应式场景使用）
    static var isLightAppearance: Bool { isLightFlag }

    /// 导航栏玻璃色调：浅色模式给白色 tint（避免采样到背景色渲染成灰），深色模式保持通透
    static var navGlassTint: Color {
        isLightFlag ? .white.opacity(0.55) : .white.opacity(0.10)
    }

    /// 导航栏未选中项图标色：浅色模式纯黑，深色模式纯白
    static var navIdle: Color {
        isLightFlag ? .black : .white.opacity(0.85)
    }

    // MARK: - 分类色阶（同一色相明/中/暗，彻底单色化）

    /// 分类色·亮（AGC / 高亮态）
    static var shadeBright: Color { adjustBrightness(Theme.shared.accent, by: 0.22) }
    /// 分类色·中（主功能）
    static var shadeBase: Color { Theme.shared.accent }
    /// 分类色·暗（次级功能）
    static var shadeDeep: Color { adjustBrightness(Theme.shared.accent, by: -0.22) }

    /// 调整亮度并轻微降饱和（用于派生同色相色阶）
    static func adjustBrightness(_ c: Color, by delta: CGFloat) -> Color {
        #if canImport(UIKit) && !os(tvOS)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: max(0, min(1, s * 0.94)),
                     brightness: max(0, min(1, b + delta)), opacity: a)
        #else
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        NSColor(c).usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: max(0, min(1, s * 0.94)),
                     brightness: max(0, min(1, b + delta)), opacity: a)
        #endif
    }

    /// 主题色表：主色 + 副色（副色用于渐变第二段）
    static let palette: [(name: String, label: String, c: (Double, Double, Double), c2: (Double, Double, Double))] = [
        ("pink",    "樱粉",   (1.00, 0.34, 0.60), (0.58, 0.32, 0.96)),
        ("purple",  "幻紫",   (0.62, 0.36, 0.98), (0.35, 0.34, 0.96)),
        ("cyan",    "青蓝",   (0.16, 0.78, 0.92), (0.25, 0.45, 0.98)),
        ("orange",  "橙霞",   (1.00, 0.55, 0.22), (0.98, 0.30, 0.45)),
        ("green",   "翠绿",   (0.25, 0.85, 0.55), (0.15, 0.70, 0.75)),
        ("gold",    "琥珀",   (0.98, 0.75, 0.25), (0.98, 0.50, 0.20)),
        ("crimson", "绯红",   (0.98, 0.30, 0.36), (0.85, 0.20, 0.55)),
        // 新增
        ("mint",    "薄荷",   (0.30, 0.86, 0.70), (0.10, 0.62, 0.80)),
        ("teal",    "松石",   (0.12, 0.76, 0.72), (0.14, 0.42, 0.74)),
        ("azure",   "湖蓝",   (0.20, 0.62, 0.96), (0.34, 0.34, 0.92)),
        ("indigo",  "靛青",   (0.38, 0.36, 0.92), (0.60, 0.30, 0.90)),
        ("lavender","薰衣草", (0.70, 0.56, 0.99), (0.46, 0.40, 0.96)),
        ("rose",    "玫瑰",   (0.96, 0.44, 0.58), (0.80, 0.24, 0.62)),
        ("peach",   "蜜桃",   (1.00, 0.64, 0.54), (0.95, 0.38, 0.50)),
        ("sunset",  "日落",   (1.00, 0.46, 0.30), (0.90, 0.22, 0.46)),
        ("lemon",   "柠檬",   (0.93, 0.85, 0.28), (0.86, 0.62, 0.24)),
        ("slate",   "石墨",   (0.40, 0.51, 0.76), (0.21, 0.27, 0.52))
    ]

    static func color(for name: String) -> Color {
        if let p = palette.first(where: { $0.name == name }) {
            return Color(red: p.c.0, green: p.c.1, blue: p.c.2)
        }
        return Color(red: 1.0, green: 0.34, blue: 0.60) // pink
    }

    /// 取色板的 RGB 分量（导出到 HTML 等非 SwiftUI 场景用）
    static func paletteRGB(for name: String) -> (r: Double, g: Double, b: Double) {
        if let p = palette.first(where: { $0.name == name }) {
            return (p.c.0, p.c.1, p.c.2)
        }
        return (1.0, 0.34, 0.60) // pink
    }

    static func secondary(for name: String) -> Color {
        if let p = palette.first(where: { $0.name == name }) {
            return Color(red: p.c2.0, green: p.c2.1, blue: p.c2.2)
        }
        return Color(red: 0.58, green: 0.32, blue: 0.96) // purple
    }

    static let presets: [(name: String, label: String)] = palette.map { ($0.name, $0.label) }
}
