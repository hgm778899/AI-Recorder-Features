import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 极简扁平卡片
// 实色深色卡底 + 细描边，无玻璃拟态/渐变/高光。

struct GlassPanel: ViewModifier {
    var radius: CGFloat = 18
    var highlight: Double = 0.9
    var stroke: Double = 0.35
    var shadowOpacity: Double = 0.35
    var tint: Color = .white

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(red: 0.13, green: 0.14, blue: 0.20))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}

extension View {
    func glass(radius: CGFloat = 18,
               highlight: Double = 0.9,
               stroke: Double = 0.35,
               shadowOpacity: Double = 0.35) -> some View {
        modifier(GlassPanel(radius: radius, highlight: highlight,
                            stroke: stroke, shadowOpacity: shadowOpacity))
    }
}

// MARK: - 极简扁平背景（纯深色，无渐变/极光）

struct AuroraBackground: View {
    var body: some View {
        Color(red: 0.07, green: 0.08, blue: 0.12)
            .ignoresSafeArea()
    }
}

// MARK: - 极简扁平按钮样式

struct GlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 12
    var padding: CGFloat = 9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, padding)
            .padding(.vertical, padding * 0.8)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.17, blue: 0.24))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// 极简扁平胶囊（设备选择器等）
struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color(red: 0.13, green: 0.14, blue: 0.20)))
            .overlay(
                Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}
