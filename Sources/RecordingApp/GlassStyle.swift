import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 液态玻璃卡片（原生 Liquid Glass / 水滴效果）
// macOS 26 / iOS 26+ 使用系统原生 glassEffect（真·水滴折射 + 按压形变）；
// 低版本回落手搓毛玻璃。
// 注意：ImageRenderer（离屏预览）与原生 glassEffect/glassEffectUnion 不兼容，
// 离屏渲染时统一退回手搓玻璃，保证开发预览工具稳定可用。

enum GlassRuntime {
    /// 是否处于离屏预览模式
    static var isOffscreenPreview: Bool {
        CommandLine.arguments.contains("--render-preview")
    }
}

struct GlassPanel: ViewModifier {
    var radius: CGFloat = 18
    var highlight: Double = 0.9
    var stroke: Double = 0.35
    var shadowOpacity: Double = 0.35
    var tint: Color = .white
    /// Liquid Glass 融合组内的元素标识（配合容器上的 glassEffectUnion）
    var unionID: String? = nil
    var namespace: Namespace.ID? = nil

    func body(content: Content) -> some View {
        if #available(macOS 26.0, iOS 26.0, *), !GlassRuntime.isOffscreenPreview {
            let g = content.glassEffect(.regular, in: .rect(cornerRadius: radius))
            if let unionID, let namespace {
                g.glassEffectID(unionID, in: namespace)
            } else {
                g
            }
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.surface(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        }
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

// MARK: - 极光背景（为液态玻璃提供折射色源）
// 彩色光斑 = 玻璃折射出彩虹感的关键，玻璃越通透，色彩越明显。

struct AuroraBackground: View {
    @ObservedObject private var theme = Theme.shared
    private let period: Double = 24
    @State private var aurora: Image?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.6)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let cycle = sin((2 * .pi * t) / period)
            let opacity = 0.85 + 0.15 * cycle
            let drift = sin((2 * .pi * t) / (period * 1.8))
            let light = theme.isLight

            ZStack {
                Theme.pageBackground

                if let aurora {
                    aurora
                        .resizable()
                        .interpolation(.high)
                        .scaleEffect(1.10 + 0.04 * drift)
                        .rotationEffect(.degrees(drift * 2.0))
                        .ignoresSafeArea()
                        .opacity(max(light ? 0.55 : 0.75, opacity))
                } else {
                    Color.clear
                        .onAppear { aurora = Self.renderAurora(light: light) }
                }

                // 主题色微光，保证玻璃折射到当前主题色
                RadialGradient(colors: [theme.accent.opacity(light ? 0.16 : 0.20), .clear],
                               center: .init(x: 0.5, y: 0.02),
                               startRadius: 20, endRadius: 560)
                    .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
        .onChange(of: theme.isLight) { _, light in
            aurora = Self.renderAurora(light: light)
        }
        .onChange(of: theme.accentName) { _, _ in
            aurora = Self.renderAurora(light: theme.isLight)
        }
    }

    private static func renderAurora(light: Bool) -> Image? {
        let size: CGFloat = 1024
        let a = rgbComponents(Theme.shared.accent)
        let b = rgbComponents(Theme.shared.accent2)
        #if os(macOS)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size), pixelsHigh: Int(size),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let cg = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        drawAuroraContent(cg: cg, size: size, light: light, a: a, b: b)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return Image(nsImage: image)
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let uiImage = renderer.image { ctx in
            drawAuroraContent(cg: ctx.cgContext, size: size, light: light, a: a, b: b)
        }
        return Image(uiImage: uiImage)
        #endif
    }

    /// 取颜色的 RGB 分量（0-1）
    private static func rgbComponents(_ c: Color) -> (CGFloat, CGFloat, CGFloat) {
        #if os(macOS)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        NSColor(c).usingColorSpace(.sRGB)?.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
        #endif
    }

    private static func drawAuroraContent(cg: CGContext, size: CGFloat, light: Bool,
                                          a: (CGFloat, CGFloat, CGFloat),
                                          b: (CGFloat, CGFloat, CGFloat)) {
        let bg: CGFloat = light ? 0.97 : 0.05
        let bgG: CGFloat = light ? 0.97 : 0.055
        let bgB: CGFloat = light ? 0.975 : 0.11
        cg.setFillColor(CGColor(red: bg, green: bgG, blue: bgB, alpha: 1))
        cg.fill(CGRect(x: 0, y: 0, width: size, height: size))

        func blob(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ opacity: CGFloat,
                  _ cx: CGFloat, _ cy: CGFloat, _ radius: CGFloat) {
            let colors = [
                CGColor(red: r, green: g, blue: b, alpha: opacity),
                CGColor(red: r, green: g, blue: b, alpha: 0)
            ] as CFArray
            guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors, locations: [0, 1]) else { return }
            cg.drawRadialGradient(grad,
                                  startCenter: CGPoint(x: cx * size, y: cy * size), startRadius: 0,
                                  endCenter: CGPoint(x: cx * size, y: cy * size), endRadius: radius,
                                  options: [])
        }

        // 光斑配色由主题主色 / 副色派生（浅色提亮、深色压暗），保证与当前主题协调
        func mix(_ c: (CGFloat, CGFloat, CGFloat), _ other: (CGFloat, CGFloat, CGFloat),
                 _ t: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            (c.0 + (other.0 - c.0) * t,
             c.1 + (other.1 - c.1) * t,
             c.2 + (other.2 - c.2) * t)
        }
        func lighten(_ c: (CGFloat, CGFloat, CGFloat), _ amount: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            mix(c, (1, 1, 1), amount)
        }
        func darken(_ c: (CGFloat, CGFloat, CGFloat), _ amount: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            mix(c, (0, 0, 0), amount)
        }

        if light {
            // 浅色：主题色淡彩光斑
            blob(lighten(a, 0.45).0, lighten(a, 0.45).1, lighten(a, 0.45).2, 0.55, 0.16, 0.06, 540)
            blob(lighten(b, 0.42).0, lighten(b, 0.42).1, lighten(b, 0.42).2, 0.50, 0.88, 0.20, 500)
            blob(lighten(mix(a, b, 0.5), 0.38).0, lighten(mix(a, b, 0.5), 0.38).1, lighten(mix(a, b, 0.5), 0.38).2, 0.42, 0.28, 0.90, 520)
            blob(lighten(b, 0.58).0, lighten(b, 0.58).1, lighten(b, 0.58).2, 0.34, 0.82, 0.82, 440)
            blob(lighten(a, 0.30).0, lighten(a, 0.30).1, lighten(a, 0.30).2, 0.32, 0.62, 0.12, 380)
            blob(lighten(mix(b, a, 0.4), 0.52).0, lighten(mix(b, a, 0.4), 0.52).1, lighten(mix(b, a, 0.4), 0.52).2, 0.28, 0.10, 0.60, 360)
        } else {
            // 深色：主题色浓郁光斑
            blob(darken(a, 0.10).0, darken(a, 0.10).1, darken(a, 0.10).2, 0.55, 0.16, 0.06, 540)
            blob(darken(b, 0.08).0, darken(b, 0.08).1, darken(b, 0.08).2, 0.50, 0.88, 0.20, 500)
            blob(darken(mix(a, b, 0.5), 0.06).0, darken(mix(a, b, 0.5), 0.06).1, darken(mix(a, b, 0.5), 0.06).2, 0.42, 0.28, 0.90, 520)
            blob(darken(b, 0.16).0, darken(b, 0.16).1, darken(b, 0.16).2, 0.32, 0.82, 0.82, 440)
            blob(darken(a, 0.04).0, darken(a, 0.04).1, darken(a, 0.04).2, 0.30, 0.62, 0.12, 380)
            blob(darken(mix(b, a, 0.4), 0.12).0, darken(mix(b, a, 0.4), 0.12).1, darken(mix(b, a, 0.4), 0.12).2, 0.26, 0.10, 0.60, 360)
        }
    }
}

// MARK: - 液态玻璃按钮

struct GlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 12
    var padding: CGFloat = 9

    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, iOS 26.0, *), !GlassRuntime.isOffscreenPreview {
            configuration.label
                .padding(.horizontal, padding)
                .padding(.vertical, padding * 0.8)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: radius))
        } else {
            configuration.label
                .padding(.horizontal, padding)
                .padding(.vertical, padding * 0.8)
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.surface(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
        }
    }
}

/// 液态玻璃胶囊（设备选择器等）
struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, iOS 26.0, *), !GlassRuntime.isOffscreenPreview {
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(.ultraThinMaterial))
                .overlay(
                    Capsule().strokeBorder(Theme.surface(0.10), lineWidth: 1)
                        .allowsHitTesting(false)
                )
        }
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}

// MARK: - Liquid Glass 融合组
// 容器上调用：内部相邻的玻璃元素（带 glassEffectID）会融合成一整片玻璃。

struct GlassGroupModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    /// 离屏渲染器（ImageRenderer）与 glassEffectUnion 不兼容，离屏预览时禁用融合
    private var isOffscreenPreview: Bool {
        CommandLine.arguments.contains("--render-preview")
    }

    func body(content: Content) -> some View {
        if #available(macOS 26.0, iOS 26.0, *), !isOffscreenPreview {
            content.glassEffectUnion(id: id, namespace: namespace)
        } else {
            content
        }
    }
}

extension View {
    func glassGroup(id: String, namespace: Namespace.ID) -> some View {
        modifier(GlassGroupModifier(id: id, namespace: namespace))
    }

    /// 融合元素标记：离屏预览时完全不调用 glassEffectID
    /// （ImageRenderer 下即使传 nil id 仍会建立 namespace 绑定，导致渲染挂起）。
    @ViewBuilder
    func glassTag(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, iOS 26.0, *), !GlassRuntime.isOffscreenPreview {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}
