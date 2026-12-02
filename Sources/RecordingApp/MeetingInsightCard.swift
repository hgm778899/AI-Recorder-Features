import SwiftUI

/// 会议洞察卡片：主导度排行、最常见应答对、打断统计。
/// 数据全部来自 `MeetingStats`（与时间轴/导出/报表同口径）。
struct MeetingInsightCard: View {
    let segments: [TranscriptSegment]
    let totalDuration: Double
    /// 点说话人 → 筛选/定位
    var onSpeakerTap: ((String) -> Void)? = nil

    @ObservedObject private var theme = Theme.shared

    private var stats: [MeetingStats.SpeakerStat] {
        MeetingStats.speakerStats(segments: segments, totalDuration: totalDuration)
    }

    private var dominance: [String: Double] {
        MeetingStats.dominance(stats: stats)
    }

    var body: some View {
        Group {
            if stats.isEmpty {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.system(size: 11, weight: .semibold))
                        Text("会议洞察")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("\(stats.count) 人参与")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.text(0.35))
                    }
                    .foregroundStyle(Theme.text(0.5))

                    // 主导度排行（降序）
                    VStack(spacing: 5) {
                        ForEach(rankedStats, id: \.id) { item in
                            Button {
                                onSpeakerTap?(item.id)
                            } label: {
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(MarkerPalette.color(at: MeetingStats.speakerColor(item.id, palette: MarkerPalette.names)))
                                        .frame(width: 7, height: 7)
                                    Text(item.id)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Theme.text(0.8))
                                        .lineLimit(1)
                                    // 主导度条
                                    GeometryReader { geo in
                                        let pct = dominance[item.id] ?? 0
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Theme.surface(0.08))
                                            Capsule()
                                                .fill(theme.accent.opacity(0.55))
                                                .frame(width: max(2, geo.size.width * pct))
                                        }
                                    }
                                    .frame(height: 5)
                                    Text("\(Int(((dominance[item.id] ?? 0) * 100).rounded()))%")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Theme.text(0.45))
                                        .frame(width: 32, alignment: .trailing)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // 对话流向（最多 2 对）
                    let top = MeetingStats.topTransitions(segments: segments, limit: 2)
                    if !top.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("对话流向")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.text(0.4))
                            ForEach(Array(top.enumerated()), id: \.offset) { _, t in
                                Text("\(t.from) → \(t.to) · \(t.count) 次")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.text(0.6))
                            }
                        }
                    }

                    // 打断统计（有人打断时才显示）
                    let intr = MeetingStats.interruptionCounts(segments: segments)
                    if !intr.isEmpty {
                        let total = intr.values.reduce(0, +)
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.orange.opacity(0.8))
                            Text("打断 \(total) 次")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.text(0.6))
                            Text(intr.sorted { $0.value > $1.value }.prefix(2)
                                .map { "\($0.key) \($0.value)" }.joined(separator: " · "))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.text(0.4))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(14)
                .padding(.horizontal, 20)
            }
        }
    }

    /// 按主导度降序（委托 MeetingStats，与导出报表一致）
    private var rankedStats: [MeetingStats.SpeakerStat] {
        MeetingStats.rankedByDominance(stats).map(\.stat)
    }
}