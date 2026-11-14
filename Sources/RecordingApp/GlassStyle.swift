import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - un-slop 设计系统
//
// 旧实现：Liquid Glass + 极光渐变背景 + 大圆角 + 多层阴影。
// 新实现：中性底色 + 实心卡片 + 发丝描边 + 小圆角（≤10）。
//
// 关键：`.glass()` / `.glassCapsule()` / `AuroraBackground()` 这些 API 名保持不变，
// 只替换内部实现 —— 全项目 60+ 调用点无需改动即可整体变扁平。
//
// 参数（radius / highlight / stroke / shadowOpacity / unionID / namespace）
// 全部保留但被忽略，仅 radius 会参与夹取（统一压到 ≤10）。

enum GlassRuntime {
    /// 是否处于离屏预览模式（保持接口兼容）
    static var isOffscreenPreview: Bool {
        CommandLine.arguments.contains("--render-preview")
    }
}

struct GlassPanel: ViewModifier {
    // 观察主题：系统深浅色切换时卡片底色/描边要跟着重绘
    // （只读全局静态色、自身不观察时，SwiftUI 会跳过 modifier body，出现"半浅半深"）
    @ObservedObject private var theme = Theme.shared

    var radius: CGFloat = 18
    var highlight: Double = 0.9
    var stroke: Double = 0.35
    var shadowOpacity: Double = 0.35
    var tint: Color = .white
    var unionID: String? = nil
    var namespace: Namespace.ID? = nil

    /// 实际圆角：压到设计系统上限
    private var flatRadius: CGFloat { min(radius, Theme.cardRadius) }

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: flatRadius, style: .continuous)
                    .fill(Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: flatRadius, style: .continuous)
                    .strokeBorder(Theme.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    func glass(radius: CGFloat = 18,
               highlight: Double = 0.9,
               stroke: Double = 0.35,
               shadowOpacity: Double = 0.35,
               unionID: String? = nil,
               namespace: Namespace.ID? = nil) -> some View {
        modifier(GlassPanel(radius: radius, highlight: highlight,
                            stroke: stroke, shadowOpacity: shadowOpacity,
                            unionID: unionID, namespace: namespace))
    }
}

// MARK: - 背景（un-slop：纯中性底，无光斑、无动画）
//
// 保留 `AuroraBackground` 这个名字，因为它是全项目 10 处页面的根背景。
// 现在只输出一个中性底色，附带一条极淡的顶部渐隐（避免大面积纯色死板）。

struct AuroraBackground: View {
    // 观察主题：切换深浅色时背景需要立即重绘
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        ZStack {
            Theme.pageBackground

            // 顶部极淡的纵向渐隐（明度差 <2%，不构成"装饰"）
            LinearGradient(
                colors: [Theme.isLightAppearance
                         ? Color.black.opacity(0.022)
                         : Color.white.opacity(0.030),
                         .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - 按钮（un-slop：实心 + 发丝线，无玻璃、无按压缩放）

struct GlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 12
    var padding: CGFloat = 9

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, padding)
            .padding(.vertical, padding * 0.8)
            .background(
                RoundedRectangle(cornerRadius: min(radius, Theme.cardRadius), style: .continuous)
                    .fill(configuration.isPressed
                          ? Theme.surface(0.09)
                          : Theme.surface(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: min(radius, Theme.cardRadius), style: .continuous)
                    .strokeBorder(Theme.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

/// 胶囊控件（设备选择器 / 搜索框）
///
/// un-slop：不再是胶囊，改为 10px 圆角矩形 + 发丝描边（更接近桌面软件的工具条）
struct GlassCapsule: ViewModifier {
    @ObservedObject private var theme = Theme.shared

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.surface(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}

// MARK: - 融合组（un-slop 后不再有玻璃，保留空实现以兼容调用点）

struct GlassGroupModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        content
    }
}

extension View {
    func glassGroup(id: String, namespace: Namespace.ID) -> some View {
        modifier(GlassGroupModifier(id: id, namespace: namespace))
    }

    /// 融合元素标记（空实现）
    @ViewBuilder
    func glassTag(_ id: String, in namespace: Namespace.ID) -> some View {
        self
    }
}
