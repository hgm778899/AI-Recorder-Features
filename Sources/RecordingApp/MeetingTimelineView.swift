import SwiftUI

/// 对话时间轴：逐人色带显示「谁在何时发言」。
/// 与章节条/波形上下同框；点击色带 seek 到该发言起点。
/// 颜色按说话人名稳定哈希取 MarkerPalette 色（同名跨视图一致）。
struct MeetingTimelineView: View {
    let turns: [MeetingStats.Turn]
    let totalDuration: Double
    var currentTime: Double = 0
    /// 点击色带 seek（秒）
    var onSeek: ((Double) -> Void)?
    /// 点到某段发言（打开详情）
    var onTurnTap: ((Int) -> Void)?

    @ObservedObject private var theme = Theme.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("对话时间轴")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.7))
                Text("\(turns.count) 段发言")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.4))
                Spacer()
                // 说话人图例（最多 4 人，超出省略）
                ForEach(uniqueSpeakers.prefix(4), id: \.self) { name in
                    HStack(spacing: 3) {
                        Circle()
                            .fill(color(for: name))
                            .frame(width: 7, height: 7)
                        Text(name)
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.5))
                            .lineLimit(1)
                    }
                }
            }

            GeometryReader { geo in
                Canvas { context, size in
                    guard totalDuration > 0 else { return }
                    let bandH: CGFloat = 16
                    let y = (size.height - bandH) / 2

                    // 底轨
                    let track = CGRect(x: 0, y: y, width: size.width, height: bandH)
                    context.fill(Path(track), with: .color(Theme.surface(0.07)))

                    // 色带：按比例铺，段间留 1px 缝
                    for turn in turns {
                        guard turn.end <= totalDuration + 0.5 else { continue }
                        let x0 = CGFloat(turn.start / totalDuration) * size.width
                        let x1 = CGFloat(min(1, turn.end / totalDuration)) * size.width
                        let w = max(2, x1 - x0 - 1)
                        let rect = CGRect(x: x0, y: y, width: w, height: bandH)
                        context.fill(
                            RoundedRectangle(cornerRadius: 3, style: .continuous).path(in: rect),
                            with: .color(color(for: turn.speaker).opacity(0.85))
                        )
                    }

                    // 播放头
                    if currentTime > 0, currentTime < totalDuration {
                        let x = CGFloat(currentTime / totalDuration) * size.width
                        let line = CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)
                        context.fill(Path(line), with: .color(Theme.text(0.55)))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            guard totalDuration > 0, let onSeek else { return }
                            let fraction = min(1, max(0, Double(value.location.x / max(1, geo.size.width))))
                            onSeek(fraction * totalDuration)
                        }
                )
                .simultaneousGesture(
                    SpatialTapGesture().onEnded { value in
                        guard totalDuration > 0, let onTurnTap else { return }
                        let t = Double(value.location.x / max(1, geo.size.width)) * totalDuration
                        if let turn = turns.first(where: { t >= $0.start && t <= $0.end }) {
                            onTurnTap(turn.id)
                        }
                    }
                )
            }
            .frame(height: 28)
        }
    }

    private var uniqueSpeakers: [String] {
        var seen: [String] = []
        for t in turns where !seen.contains(t.speaker) { seen.append(t.speaker) }
        return seen
    }

    private func color(for name: String) -> Color {
        MarkerPalette.color(at: MeetingStats.speakerColor(name, palette: MarkerPalette.names))
    }
}
