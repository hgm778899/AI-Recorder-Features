import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 极简玻璃卡片
// 毛玻璃材质 + 细描边，去掉花哨的渐变高光，干净且有玻璃质感。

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
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            )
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

// MARK: - 极简玻璃背景
// 纯深色底 + 一层极淡主题色光晕（给毛玻璃提供折射层次，不喧宾夺主）

struct AuroraBackground: View {
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.08, blue: 0.12)
            RadialGradient(colors: [theme.accent.opacity(0.13), .clear],
                           center: .init(x: 0.5, y: 0.05),
                           startRadius: 20, endRadius: 620)
                .ignoresSafeArea()
            RadialGradient(colors: [theme.accent2.opacity(0.10), .clear],
                           center: .init(x: 0.15, y: 1.0),
                           startRadius: 20, endRadius: 520)
                .ignoresSafeArea()
        }
        .ignoresSafeArea()
    }
}

// MARK: - 极简玻璃按钮样式

struct GlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 12
    var padding: CGFloat = 9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, padding)
            .padding(.vertical, padding * 0.8)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// 极简玻璃胶囊（设备选择器等）
struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(
                Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}
