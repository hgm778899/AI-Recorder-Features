import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - 动态字体
extension Font {
    /// 随系统「动态字体」缩放的字号（iOS）；macOS 无全局动态字体，保持原字号。
    /// 用于正文/标题等阅读性文字；装饰性微标签可继续用固定字号。
    static func scaled(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        #if os(iOS)
        let scaledSize = UIFontMetrics.default.scaledValue(for: size)
        return .system(size: scaledSize, weight: weight, design: design)
        #else
        return .system(size: size, weight: weight, design: design)
        #endif
    }
}

// MARK: - 无障碍便捷修饰
extension View {
    /// 为图标按钮补充 VoiceOver 朗读标签与提示。
    func a11y(_ label: String, hint: String? = nil) -> some View {
        self.accessibilityLabel(label)
            .accessibilityHint(hint ?? "")
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: - 安全的数组下标
extension Array {
    /// 越界时返回 nil，避免崩溃
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}