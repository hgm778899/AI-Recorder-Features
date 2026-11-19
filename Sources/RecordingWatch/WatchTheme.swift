#if os(watchOS)
import SwiftUI

/// Watch 端轻量主题：只读取主 App 的主题色，不依赖 Theme 类型。
enum WatchTheme {
    static let page = Color.black

    static func text(_ opacity: Double = 1) -> Color {
        Color.white.opacity(opacity)
    }

    static let hairline = Color.white.opacity(0.12)

    static var accent: Color {
        let suite = "group.com.nick.recordingapp"
        let name = UserDefaults(suiteName: suite)?.string(forKey: "settings.themeAccent")
            ?? UserDefaults.standard.string(forKey: "settings.themeAccent")
            ?? "pink"
        switch name {
        case "rose":     return Color(red: 0.96, green: 0.44, blue: 0.58)
        case "peach":    return Color(red: 1.00, green: 0.64, blue: 0.54)
        case "sunset":   return Color(red: 1.00, green: 0.46, blue: 0.30)
        case "lemon":    return Color(red: 0.93, green: 0.85, blue: 0.28)
        case "mint":     return Color(red: 0.30, green: 0.86, blue: 0.70)
        case "teal":     return Color(red: 0.12, green: 0.76, blue: 0.72)
        case "azure":    return Color(red: 0.20, green: 0.62, blue: 0.96)
        case "indigo":   return Color(red: 0.38, green: 0.36, blue: 0.92)
        case "lavender": return Color(red: 0.70, green: 0.56, blue: 0.99)
        case "slate":    return Color(red: 0.40, green: 0.51, blue: 0.76)
        default:         return Color(red: 1.0, green: 0.34, blue: 0.60)
        }
    }
}

enum WatchFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%02d:%02d", m, s)
    }
}
#endif
