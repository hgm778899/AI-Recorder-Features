import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 液态玻璃卡片（原生 Liquid Glass / 水滴效果）
// macOS 26 / iOS 26+ 使用系统原生 glassEffect（真·水滴折射 + 按压形变）；
// 低版本回落手搓毛玻璃。

struct GlassPanel: ViewModifier {
    var radius: CGFloat = 18
    var highlight: Double = 0.9
    var stroke: Double = 0.35
    var shadowOpacity: Double = 0.35
    var tint: Color = .white

    func body(content: Content) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: radius))
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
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
               shadowOpacity: Double = 0.35) -> some View {
        modifier(GlassPanel(radius: radius, highlight: highlight,
                            stroke: stroke, shadowOpacity: shadowOpacity))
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

            ZStack {
                Color(red: 0.05, green: 0.055, blue: 0.11)

                if let aurora {
                    aurora
                        .resizable()
                        .interpolation(.high)
                        .scaleEffect(1.10 + 0.04 * drift)
                        .rotationEffect(.degrees(drift * 2.0))
                        .ignoresSafeArea()
                        .opacity(max(0.75, opacity))
                } else {
                    Color.clear
                        .onAppear { aurora = Self.renderAurora() }
                }

                // 主题色微光，保证玻璃折射到当前主题色
                RadialGradient(colors: [theme.accent.opacity(0.20), .clear],
                               center: .init(x: 0.5, y: 0.02),
                               startRadius: 20, endRadius: 560)
                    .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
    }

    private static func renderAurora() -> Image? {
        let size: CGFloat = 1024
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
        drawAuroraContent(cg: cg, size: size)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return Image(nsImage: image)
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let uiImage = renderer.image { ctx in
            drawAuroraContent(cg: ctx.cgContext, size: size)
        }
        return Image(uiImage: uiImage)
        #endif
    }

    private static func drawAuroraContent(cg: CGContext, size: CGFloat) {
        cg.setFillColor(CGColor(red: 0.05, green: 0.055, blue: 0.11, alpha: 1))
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

        // 彩虹感色源：玻璃折射后呈现彩色光晕
        blob(0.48, 0.24, 0.78, 0.55, 0.16, 0.06, 540)   // 紫
        blob(0.20, 0.42, 0.92, 0.50, 0.88, 0.20, 500)   // 蓝
        blob(0.70, 0.32, 0.88, 0.42, 0.28, 0.90, 520)   // 紫粉
        blob(0.24, 0.66, 0.82, 0.32, 0.82, 0.82, 440)   // 青
        blob(0.95, 0.55, 0.35, 0.30, 0.62, 0.12, 380)   // 橙
        blob(0.35, 0.75, 0.55, 0.26, 0.10, 0.60, 360)   // 绿青
    }
}

// MARK: - 液态玻璃按钮

struct GlassButtonStyle: ButtonStyle {
    var radius: CGFloat = 12
    var padding: CGFloat = 9

    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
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
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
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
        if #available(macOS 26.0, iOS 26.0, *) {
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
                    Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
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
