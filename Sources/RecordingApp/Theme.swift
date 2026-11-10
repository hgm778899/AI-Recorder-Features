import SwiftUI

/// 3.0 设计系统：统一主题色 / 渐变 / 玻璃质感。
/// 主题色可在「设置」里切换，全局实时生效。
final class Theme: ObservableObject {
    static let shared = Theme()
    private static let key = "settings.themeAccent"

    @Published var accentName: String {
        didSet { UserDefaults.standard.set(accentName, forKey: Self.key) }
    }

    /// 是否浅色外观
    @Published var isLight: Bool {
        didSet { UserDefaults.standard.set(isLight, forKey: "settings.appearance") }
    }

    init() {
        accentName = UserDefaults.standard.string(forKey: Self.key) ?? "pink"
        isLight = UserDefaults.standard.integer(forKey: "settings.appearance") == 1
    }

    var accent: Color { Self.color(for: accentName) }
    var accent2: Color { Self.secondary(for: accentName) }

    var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent2],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - 语义色（浅色自动反相，保持原有视觉层级）

    /// 主文字：深色模式白，浅色模式深灰。opacity 保留原有层级。
    static func text(_ opacity: Double = 1) -> Color {
        isLightFlag ? Color(red: 0.12, green: 0.12, blue: 0.15).opacity(opacity)
                    : Color.white.opacity(opacity)
    }

    /// 表面色（描边 / 填充 / 分隔线）：深色模式白，浅色模式黑。
    static func surface(_ opacity: Double) -> Color {
        isLightFlag ? Color.black.opacity(opacity * 0.85) : Color.white.opacity(opacity)
    }

    /// 页面底色
    static var pageBackground: Color {
        isLightFlag ? Color(red: 0.955, green: 0.955, blue: 0.965)
                    : Color(red: 0.05, green: 0.055, blue: 0.11)
    }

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
    static var shadeDeep: Color { adjustBrightness(Theme.shared.accent2, by: -0.10) }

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

    static func color(for name: String) -> Color {
        switch name {
        case "purple": return Color(red: 0.62, green: 0.36, blue: 0.98)
        case "cyan":   return Color(red: 0.16, green: 0.78, blue: 0.92)
        case "orange": return Color(red: 1.0, green: 0.55, blue: 0.22)
        case "green":  return Color(red: 0.25, green: 0.85, blue: 0.55)
        case "gold":   return Color(red: 0.98, green: 0.75, blue: 0.25)
        case "crimson":return Color(red: 0.98, green: 0.30, blue: 0.36)
        default:       return Color(red: 1.0, green: 0.34, blue: 0.60) // pink
        }
    }

    static func secondary(for name: String) -> Color {
        switch name {
        case "purple": return Color(red: 0.35, green: 0.34, blue: 0.96)
        case "cyan":   return Color(red: 0.25, green: 0.45, blue: 0.98)
        case "orange": return Color(red: 0.98, green: 0.30, blue: 0.45)
        case "green":  return Color(red: 0.15, green: 0.70, blue: 0.75)
        case "gold":   return Color(red: 0.98, green: 0.50, blue: 0.20)
        case "crimson":return Color(red: 0.85, green: 0.20, blue: 0.55)
        default:       return Color(red: 0.58, green: 0.32, blue: 0.96) // purple
        }
    }

    static let presets: [(name: String, label: String)] = [
        ("pink", "樱粉"), ("purple", "幻紫"), ("cyan", "青蓝"),
        ("orange", "橙霞"), ("green", "翠绿"), ("gold", "琥珀"), ("crimson", "绯红")
    ]
}
