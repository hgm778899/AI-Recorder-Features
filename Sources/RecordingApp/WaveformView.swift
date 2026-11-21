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
var waveColorLow: Color { Theme.shared.accent.opacity(0.55) }
var waveColorMid: Color { Theme.shared.accent }
var waveColorHigh: Color { Theme.shared.accent }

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
    /// 已录时长（秒），用于把标记换算成位置
    var duration: Double = 0
    /// 标记点（带分组，用于着色）
    var markers: [RecordingMarker] = []
    /// 点击波形时的回调（比例 0~1）
    var onTap: ((Double) -> Void)?
    /// 标记点被点击（时间秒）
    var onMarkerTap: ((Double) -> Void)?

    @ObservedObject private var groupStore = MarkerGroupStore.shared

    private let barCount = 72

    var body: some View {
        Canvas { context, size in
            let maxHeight = size.height
            let slot = size.width / CGFloat(barCount)
            let barWidth = max(2.0, slot * 0.55)
            let radius = barWidth / 2
            // 标记轨道高度
            let trackH: CGFloat = markers.isEmpty ? 0 : 12
            let waveH = maxHeight - trackH

            // 先把所有条形算成矩形，再一次性裁剪 + 一次渐变填充
            var rects = [CGRect]()
            rects.reserveCapacity(barCount)
            for i in 0..<barCount {
                let value = level(at: i)
                let x = CGFloat(i) * slot + (slot - barWidth) / 2
                let h = max(3.0, CGFloat(min(1, value)) * (waveH - 8))
                let y = (waveH - h) / 2
                rects.append(CGRect(x: x, y: y, width: barWidth, height: h))
            }

            // 完全没有电平数据时（尚未开录 / 输入设备无信号），
            // 用更淡的基线，避免一条 3px 虚线看起来像故障
            let alpha: CGFloat = active ? 1.0 : 0.3

            context.withCGContext { cg in
                let path = CGMutablePath()
                for rect in rects {
                    // 圆角不能超过高度的一半，否则 CoreGraphics 会断言失败
                    let r = min(radius, rect.height / 2, rect.width / 2)
                    path.addRoundedRect(in: rect, cornerWidth: r, cornerHeight: r)
                }
                cg.addPath(path)
                cg.clip()

                let colors: [CGColor] = active
                    ? [cgColor(waveColorLow), cgColor(waveColorMid), cgColor(waveColorHigh)]
                    : [cgColor(Theme.text(0.22)), cgColor(Theme.text(0.22)), cgColor(Theme.text(0.22))]
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors as CFArray,
                    locations: [0, 0.5, 1]
                ) {
                    cg.setAlpha(alpha)
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 0, y: waveH / 2),
                        end: CGPoint(x: size.width, y: waveH / 2),
                        options: []
                    )
                }
            }

            // 标记轨道：底部一条细线 + 每个标记一个三角旗
            if !markers.isEmpty, duration > 0 {
                let trackY = waveH + trackH / 2
                // 底线
                let base = CGRect(x: 0, y: trackY - 0.5, width: size.width, height: 1)
                context.fill(Path(base), with: .color(Theme.surface(0.18)))

                for m in markers {
                    let frac = min(1, max(0, m.time / duration))
                    let x = CGFloat(frac) * size.width
                    // 按分组着色，未分组用主题色
                    let color = markerColor(m)
                    // 竖线
                    let line = CGRect(x: x - 0.75, y: waveH, width: 1.5, height: trackH)
                    context.fill(Path(line), with: .color(color.opacity(0.85)))
                    // 顶部小三角
                    var tri = Path()
                    tri.move(to: CGPoint(x: x - 3.5, y: waveH - 1))
                    tri.addLine(to: CGPoint(x: x + 3.5, y: waveH - 1))
                    tri.addLine(to: CGPoint(x: x, y: waveH + 4))
                    tri.closeSubpath()
                    context.fill(tri, with: .color(color))
                }
            }
        }
        .frame(height: 132)
        .contentShape(Rectangle())
        .gesture(
            SpatialTapGesture()
                .onEnded { value in
                    // 先判断是否点在标记上（点击标记优先）
                    if !markers.isEmpty, duration > 0 {
                        let x = value.location.x
                        let w = value.location.x > 0 ? max(1, geometryWidth) : 1
                        for m in markers {
                            let mx = CGFloat(min(1, max(0, m.time / duration))) * w
                            if abs(mx - x) < 10 {
                                onMarkerTap?(m.time)
                                return
                            }
                        }
                    }
                    let w = max(1, geometryWidth)
                    onTap?(min(1, max(0, Double(value.location.x / w))))
                }
        )
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newValue in
            geometryWidth = newValue
        }
    }

    @State private var geometryWidth: CGFloat = 1

    /// 标记颜色：分组色优先，其次自定义色，最后主题色
    private func markerColor(_ marker: RecordingMarker) -> Color {
        if marker.colorIndex >= 0 { return MarkerPalette.color(at: marker.colorIndex) }
        let gi = groupStore.colorIndex(of: marker.group)
        if gi >= 0 { return MarkerPalette.color(at: gi) }
        return Theme.shared.accent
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
/// 输入削波提示：录音面板与检查器共用
struct ClippingBadge: View {
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: compact ? 8 : 9, weight: .semibold))
            Text(compact ? String(localized: "削波") : String(localized: "削波 · 请调低输入"))
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, compact ? 6 : 7)
        .padding(.vertical, 3)
        .background(Color.orange.opacity(0.15), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.3), lineWidth: 1))
    }
}

struct LevelMeterView: View {
    @ObservedObject var meter: MeterModel
    let isRecording: Bool

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.surface(0.055))
                        Capsule()
                            .fill(
                                Theme.surface(0.06)
                            )
                        Capsule()
                            .fill(waveColorMid)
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
