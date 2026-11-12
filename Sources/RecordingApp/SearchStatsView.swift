import SwiftUI
import Charts

/// 全局搜索结果统计图：按时间分布 + 按来源排行 + 概览数字。
struct SearchStatsView: View {
    let groups: [GlobalSearch.Group]
    let query: String
    var onSelectSource: ((UUID) -> Void)?

    @State private var granularity: SearchAggregation.Granularity = .hour

    private var overview: SearchAggregation.Overview {
        SearchAggregation.overview(groups: groups)
    }

    private var timeBuckets: [SearchAggregation.TimeBucket] {
        SearchAggregation.byTime(groups: groups, granularity: granularity)
    }

    private var sources: [SearchAggregation.SourceStat] {
        SearchAggregation.bySource(groups: groups)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 概览数字
            HStack(spacing: 8) {
                statTile(value: "\(overview.totalHits)", label: String(localized: "处命中"))
                statTile(value: "\(overview.recordingCount)", label: String(localized: "条录音"))
                statTile(value: String(format: "%.1f", overview.averagePerRecording), label: String(localized: "平均每条"))
                statTile(value: formatDuration(overview.timeSpan), label: String(localized: "时间跨度"))
            }

            // 时间分布图
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(String(localized: "时间分布"), systemImage: "clock")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.45))
                    Spacer()
                    Picker("", selection: $granularity) {
                        ForEach(SearchAggregation.Granularity.allCases) { g in
                            Text(g.title).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .scaleEffect(0.85, anchor: .trailing)
                }

                if timeBuckets.isEmpty {
                    Text(String(localized: "没有可统计的命中"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.35))
                } else {
                    Chart(timeBuckets) { bucket in
                        BarMark(
                            x: .value(String(localized: "时间"), bucket.label),
                            y: .value(String(localized: "命中"), bucket.count)
                        )
                        .foregroundStyle(
                            bucket.count > 0
                            ? Theme.shared.accent.opacity(0.85)
                            : Theme.surface(0.1)
                        )
                        .cornerRadius(3)
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                            AxisValueLabel()
                                .font(.system(size: 9))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { _ in
                            AxisGridLine().foregroundStyle(Theme.surface(0.08))
                            AxisValueLabel().font(.system(size: 9))
                        }
                    }
                    .frame(height: 110)
                }
            }

            // 来源排行
            VStack(alignment: .leading, spacing: 6) {
                Label(String(localized: "来源排行"), systemImage: "list.number")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))

                if sources.isEmpty {
                    Text(String(localized: "没有可统计的命中"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.35))
                } else {
                    ForEach(sources) { s in
                        Button {
                            onSelectSource?(s.id)
                        } label: {
                            HStack(spacing: 7) {
                                Text(s.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.text(0.78))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                // 迷你条形
                                GeometryReader { geo in
                                    let maxCount = max(1, sources.first?.count ?? 1)
                                    Capsule()
                                        .fill(Theme.shared.accent.opacity(0.75))
                                        .frame(width: max(3, geo.size.width * CGFloat(s.count) / CGFloat(maxCount)),
                                               height: 5)
                                        .frame(maxHeight: .infinity, alignment: .center)
                                }
                                .frame(width: 70, height: 12)

                                Text("\(s.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.text(0.5))
                                    .frame(width: 22, alignment: .trailing)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .glass(radius: 18, unionID: "searchStats", namespace: nil)
        .padding(.horizontal, 20)
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.shared.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.4))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
