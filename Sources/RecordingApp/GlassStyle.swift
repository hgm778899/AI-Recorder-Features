import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - 液态玻璃面板
// macOS 26 / iOS 26+ 使用系统原生 Liquid Glass；低版本用精修的手搓玻璃兜底。

struct GlassPanel: ViewModifier {
    var radius: CGFloat = 18
    var highlight: Double = 0.9
    var stroke: Double = 0.35
    var shadowOpacity: Double = 0.35
    var tint: Color = .white

    func body(content: Content) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    tint.opacity(0.30 * highlight),
                                    tint.opacity(0.06),
                                    tint.opacity(0.02)
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [tint.opacity(stroke), tint.opacity(stroke * 0.25)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                )
                .overlay(
                    // 顶部内高光：卡片上缘一条亮线，立体感更强
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [tint.opacity(0.55), tint.opacity(0.02), tint.opacity(0)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1.2
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(shadowOpacity), radius: radius * 0.7, y: radius * 0.35)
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

// MARK: - 极光背景（静态渲染 + 轻量呼吸/漂移动画，空闲 CPU 极低）

struct AuroraBackground: View {
    private let period: Double = 22
    @State private var aurora: Image?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let cycle = sin((2 * .pi * t) / period)
            let opacity = 0.82 + 0.18 * cycle
            let drift = sin((2 * .pi * t) / (period * 1.7))

            ZStack {
                Color(red: 0.04, green: 0.045, blue: 0.12)

                if let aurora {
                    aurora
                        .resizable()
                        .interpolation(.high)
                        .scaleEffect(1.08 + 0.04 * drift)
                        .rotationEffect(.degrees(drift * 2.5))
                        .ignoresSafeArea()
                        .opacity(max(0.6, opacity))
                } else {
                    Color.clear
                        .onAppear { aurora = Self.renderAurora() }
                }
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
        cg.setFillColor(CGColor(red: 0.035, green: 0.04, blue: 0.10, alpha: 1))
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

        // 深邃冷调基底：蓝紫为主，粉/青点缀，层次更丰富
        blob(0.42, 0.22, 0.70, 0.50, 0.18, 0.08, 560)   // 深紫
        blob(0.18, 0.38, 0.88, 0.42, 0.90, 0.22, 520)   // 蓝
        blob(0.62, 0.30, 0.88, 0.34, 0.30, 0.92, 520)   // 紫粉
        blob(0.22, 0.62, 0.78, 0.26, 0.82, 0.84, 440)   // 青
        blob(0.88, 0.42, 0.38, 0.20, 0.62, 0.16, 400)   // 暖橙点缀
        blob(0.32, 0.50, 0.95, 0.22, 0.08, 0.55, 360)   // 左上蓝
    }
}

// MARK: - 玻璃按钮样式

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
                    .fill(
                        LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// 玻璃胶囊（设备选择器等）
struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(
                Capsule().fill(
                    LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .allowsHitTesting(false)
            )
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}
