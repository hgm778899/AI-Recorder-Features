import SwiftUI

// MARK: - 星空粒子背景（录音时随音量起舞，零定时器，靠电平驱动重绘）

struct ParticleFieldView: View {
    let level: Float
    private let count = 42

    var body: some View {
        Canvas { context, size in
            let lv = Double(min(1, max(0, level)))
            for i in 0..<count {
                let seed = (Double(i) * 0.6180339887498949).truncatingRemainder(dividingBy: 1.0)
                let angle = seed * 2 * .pi
                let baseRadius = (0.25 + seed * 0.75) * Double(min(size.width, size.height)) * 0.44
                let radius = baseRadius + (1 - seed) * lv * Double(min(size.width, size.height)) * 0.18
                let cx = Double(size.width / 2) + cos(angle) * radius
                let cy = Double(size.height / 2) + sin(angle) * radius * 0.82

                let d = CGFloat(1.2 + seed * 2.2 + lv * 2.6)
                let hue = Double(i % 3) / 3.0 + (i.isMultiple(of: 2) ? 0.5 : 0.05)
                let color = Color(hue: hue, saturation: 0.7, brightness: 0.9)
                    .opacity(0.25 + lv * 0.5)

                context.fill(
                    Path(ellipseIn: CGRect(x: cx - d / 2, y: cy - d / 2, width: d, height: d)),
                    with: .color(color)
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 语音趣味统计（基于转写分段）

struct SpeechStats {
    let totalDuration: Double
    let charCount: Int
    let speakingTime: Double
    let speechRatio: Double        // 说话占比 0-1
    let wordsPerMinute: Double     // 字/分钟
    let goldLine: String           // 金句 = 最长一句

    static func compute(segments: [TranscriptSegment], totalDuration: Double) -> SpeechStats? {
        guard !segments.isEmpty, totalDuration > 0.5 else { return nil }

        let chars = segments.reduce(0) { $0 + $1.text.count }
        var speaking: Double = 0
        var longest = ("", 0.0)
        for (i, seg) in segments.enumerated() {
            let end = i + 1 < segments.count ? segments[i + 1].time : totalDuration
            let dur = min(max(2.0, end - seg.time), 12.0)
            speaking += dur
            if Double(seg.text.count) > longest.1 { longest = (seg.text, Double(seg.text.count)) }
        }
        guard speaking > 0 else { return nil }

        let ratio = min(1, max(0, speaking / totalDuration))
        let wpm = Double(chars) / (speaking / 60)
        return SpeechStats(totalDuration: totalDuration,
                           charCount: chars,
                           speakingTime: speaking,
                           speechRatio: ratio,
                           wordsPerMinute: wpm,
                           goldLine: longest.0)
    }
}

// MARK: - 分享卡片（渲染成图片，供分享/发朋友圈）

struct ShareCardView: View {
    let title: String
    let duration: TimeInterval
    let date: Date
    let waveform: [Float]
    let mood: String?
    let stats: SpeechStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text("\(formatDuration(duration)) · \(Self.dateText(date))")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                if let mood {
                    Text(mood)
                        .font(.system(size: 40))
                } else {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }

            Spacer(minLength: 18)

            // 波形
            WaveformBars(bars: waveform)
                .frame(height: 96)
                .padding(.horizontal, 2)

            Spacer(minLength: 18)

            if let stats {
                HStack(spacing: 16) {
                    statCell(value: "\(Int(stats.wordsPerMinute))", unit: "字/分")
                    statCell(value: String(format: "%d%%", Int(stats.speechRatio * 100)), unit: "说话占比")
                    statCell(value: "\(stats.charCount)", unit: "字数")
                }
                .padding(.bottom, 14)
            }

            if !(stats?.goldLine.isEmpty ?? true) {
                Text("「\(stats?.goldLine ?? "")」")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
                    .padding(.bottom, 10)
            }

            HStack {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 11))
                Text("用「录音」App 录制 · 所有内容仅保存在本机")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.4))
        }
        .padding(28)
        .frame(width: 640, height: 420)
        .background(
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.06, blue: 0.20),
                         Color(red: 0.20, green: 0.08, blue: 0.34),
                         Color(red: 0.05, green: 0.04, blue: 0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
    }

    private func statCell(value: String, unit: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(LocalizedStringKey(unit))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    nonisolated private static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}

/// 分享卡片里用的波形（横条）
struct WaveformBars: View {
    let bars: [Float]

    var body: some View {
        Canvas { context, size in
            guard !bars.isEmpty else { return }
            let slot = size.width / CGFloat(bars.count)
            let width = max(2.0, slot * 0.6)
            for (i, v) in bars.enumerated() {
                let h = max(3.0, CGFloat(min(1, max(0, v))) * (size.height - 4))
                let x = CGFloat(i) * slot + (slot - width) / 2
                let rect = CGRect(x: x, y: (size.height - h) / 2, width: width, height: h)
                let color = waveColor(t: Double(min(1, v)))
                context.fill(
                    RoundedRectangle(cornerRadius: width / 2).path(in: rect),
                    with: .color(color.opacity(0.85))
                )
            }
        }
    }
}
