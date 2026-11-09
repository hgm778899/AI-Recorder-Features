import SwiftUI

/// 3.0 设计系统：统一主题色 / 渐变 / 玻璃质感。
/// 主题色可在「设置」里切换，全局实时生效。
final class Theme: ObservableObject {
    static let shared = Theme()
    private static let key = "settings.themeAccent"

    @Published var accentName: String {
        didSet { UserDefaults.standard.set(accentName, forKey: Self.key) }
    }

    init() {
        accentName = UserDefaults.standard.string(forKey: Self.key) ?? "pink"
    }

    var accent: Color { Self.color(for: accentName) }
    var accent2: Color { Self.secondary(for: accentName) }

    var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent2],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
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
