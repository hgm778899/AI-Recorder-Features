import SwiftUI
#if os(macOS)
import AppKit
private func cgColor(_ c: Color) -> CGColor { NSColor(c).cgColor }
#else
import UIKit
private func cgColor(_ c: Color) -> CGColor { UIColor(c).cgColor }
#endif

// MARK: - 颜色插值
func lerpRGB(_ r1: Double, _ g1: Double, _ b1: Double,
             _ r2: Double, _ g2: Double, _ b2: Double, by t: Double) -> Color {
    Color(
        red: r1 + (r2 - r1) * t,
        green: g1 + (g2 - g1) * t,
        blue: b1 + (b2 - b1) * t
    )
}

// 波形渐变：跟随主题色（accent2 → accent → accent2），各主题下保持协调
var waveColorLow: Color { Theme.shared.accent2.opacity(0.9) }
var waveColorMid: Color { Theme.shared.accent }
var waveColorHigh: Color { Theme.shared.accent2 }

/// 跨平台线性混色
func blendColor(_ c1: Color, _ c2: Color, _ amount: Double) -> Color {
    let a = max(0, min(1, amount))
    #if canImport(UIKit) && !os(tvOS)
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, al1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, al2: CGFloat = 0
    UIColor(c1).getRed(&r1, green: &g1, blue: &b1, alpha: &al1)
    UIColor(c2).getRed(&r2, green: &g2, blue: &b2, alpha: &al2)
    return Color(red: r1 + (r2 - r1) * a,
                 green: g1 + (g2 - g1) * a,
                 blue: b1 + (b2 - b1) * a,
                 opacity: al1 + (al2 - al1) * a)
    #else
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, al1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, al2: CGFloat = 0
    NSColor(c1).usingColorSpace(.sRGB)?.getRed(&r1, green: &g1, blue: &b1, alpha: &al1)
    NSColor(c2).usingColorSpace(.sRGB)?.getRed(&r2, green: &g2, blue: &b2, alpha: &al2)
    return Color(red: r1 + (r2 - r1) * a,
                 green: g1 + (g2 - g1) * a,
                 blue: b1 + (b2 - b1) * a,
                 opacity: al1 + (al2 - al1) * a)
    #endif
}

func waveColor(t: Double) -> Color {
    let t = max(0, min(1, t))
    if t < 0.5 {
        return blendColor(waveColorLow, waveColorMid, t / 0.5)
    }
    return blendColor(waveColorMid, waveColorHigh, (t - 0.5) / 0.5)
}

/// 实时波形可视化：居中对称条形，带渐变辉光
struct WaveformView: View {
    @ObservedObject var meter: MeterModel
    let active: Bool

    private let barCount = 72

    var body: some View {
        Canvas { context, size in
            let maxHeight = size.height
            let slot = size.width / CGFloat(barCount)
            let barWidth = max(2.0, slot * 0.55)
            let radius = barWidth / 2

            // 先把所有条形算成矩形，再一次性裁剪 + 一次渐变填充
            var rects = [CGRect]()
            rects.reserveCapacity(barCount)
            for i in 0..<barCount {
                let value = level(at: i)
                let x = CGFloat(i) * slot + (slot - barWidth) / 2
                let h = max(3.0, CGFloat(min(1, value)) * (maxHeight - 8))
                let y = (maxHeight - h) / 2
                rects.append(CGRect(x: x, y: y, width: barWidth, height: h))
            }

            let alpha: CGFloat = active ? 1.0 : 0.30

            context.withCGContext { cg in
                let path = CGMutablePath()
                for rect in rects {
                    // 圆角不能超过高度的一半，否则 CoreGraphics 会断言失败
                    let r = min(radius, rect.height / 2, rect.width / 2)
                    path.addRoundedRect(in: rect, cornerWidth: r, cornerHeight: r)
                }
                cg.addPath(path)
                cg.clip()

                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [cgColor(waveColorLow),
                             cgColor(waveColorMid),
                             cgColor(waveColorHigh)] as CFArray,
                    locations: [0, 0.5, 1]
                ) {
                    cg.setAlpha(alpha)
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 0, y: size.height / 2),
                        end: CGPoint(x: size.width, y: size.height / 2),
                        options: []
                    )
                }
            }
        }
        .frame(height: 132)
    }

    /// 录音时用真实数据；待机时给一条安静的静态波纹
    private func level(at index: Int) -> Float {
        if active {
            let data = meter.waveform
            guard !data.isEmpty else { return 0 }
            let start = max(0, data.count - barCount)
            let j = start + index
            return j < data.count ? data[j] : 0
        }
        let t = Double(index) / Double(max(1, barCount - 1))
        let wave = sin(t * Double.pi * 3.0) * 0.5 + 0.5
        return Float(0.14 + wave * 0.22)
    }
}

/// 实时电平条
struct LevelMeterView: View {
    @ObservedObject var meter: MeterModel
    let isRecording: Bool

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.ultraThinMaterial)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Theme.surface(0.2), Theme.surface(0.04)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                            )
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [waveColorLow, waveColorMid, waveColorHigh],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            // 用 scaleEffect 代替改宽度，避免每帧触发布局
                            .scaleEffect(x: max(0.001, CGFloat(min(1, meter.level))), y: 1, anchor: .leading)
                            .opacity(meter.level > 0.01 ? 1 : 0)
                    }
                }
                .frame(height: 7)

                Text(String(format: "%3d%%", Int(meter.peak * 100)))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text(0.5))
                    .frame(width: 42, alignment: .trailing)
            }

            HStack {
                Text(isRecording ? "输入电平" : "待机")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.35))
                Spacer()
                Text(String(format: "%.0f dB", 20 * log10(max(0.0001, Double(meter.level)))))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(meter.level > 0.8 ? .red : Theme.surface(0.35))
            }
        }
    }
}
