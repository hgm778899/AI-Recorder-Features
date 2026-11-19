import SwiftUI

/// 全局搜索结果统计：一行摘要 + 时间分布条形 + 来源排行。
/// 不再使用四张等宽数字卡片，保持和统计页一致的信息密度。
struct SearchStatsView: View {
    let groups: [GlobalSearch.Group]
    let query: String
    var onSelectSource: ((UUID) -> Void)?

    @State private var granularity: SearchAggregation.Granularity = .hour
    @ObservedObject private var theme = Theme.shared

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
        VStack(alignment: .leading, spacing: 14) {
            overviewRow

            Rectangle().fill(Theme.cardBorder).frame(height: 1)

            timeSection

            Rectangle().fill(Theme.cardBorder).frame(height: 1)

            sourceSection
        }
        .padding(16)
        .glass(radius: 12, unionID: "searchStats", namespace: nil)
    }

    // MARK: - 摘要

    private var overviewRow: some View {
        HStack(spacing: 0) {
            metric("\(overview.totalHits)", "处命中")
            metricDivider
            metric("\(overview.recordingCount)", "条录音")
            metricDivider
            metric(String(format: "%.1f", overview.averagePerRecording), "平均每条")
            metricDivider
            metric(formatDuration(overview.timeSpan), "时间跨度")
        }
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Theme.cardBorder)
            .frame(width: 1, height: 24)
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(LocalizedStringKey(label))
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.4))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10)
    }

    // MARK: - 时间分布

    private var timeSection: some View {
        let shown = timeBuckets.filter { $0.count > 0 }
        let maxCount = max(shown.map(\.count).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("时间分布")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                granularitySwitch
            }

            if shown.isEmpty {
                Text("没有可统计的命中")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.35))
            } else {
                ForEach(shown.prefix(8)) { bucket in
                    HStack(spacing: 10) {
                        Text(bucket.label)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.5))
                            .lineLimit(1)
                            .frame(width: 58, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.surface(0.055))
                                Capsule()
                                    .fill(theme.accent.opacity(0.62))
                                    .frame(width: max(4, geo.size.width * CGFloat(bucket.count) / CGFloat(maxCount)))
                            }
                        }
                        .frame(height: 5)
                        Text("\(bucket.count)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.5))
                            .frame(width: 22, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var granularitySwitch: some View {
        HStack(spacing: 2) {
            ForEach(SearchAggregation.Granularity.allCases) { g in
                let on = granularity == g
                Button {
                    granularity = g
                } label: {
                    Text(g.title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(on ? theme.accent : Theme.text(0.45))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(on ? theme.accent.opacity(0.13) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.surface(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
    }

    // MARK: - 来源排行

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("来源排行")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text(0.45))

            if sources.isEmpty {
                Text("没有可统计的命中")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.35))
            } else {
                ForEach(sources) { s in
                    Button {
                        onSelectSource?(s.id)
                    } label: {
                        HStack(spacing: 9) {
                            Text(s.title)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text(0.78))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            GeometryReader { geo in
                                let maxCount = max(1, sources.first?.count ?? 1)
                                Capsule()
                                    .fill(theme.accent.opacity(0.55))
                                    .frame(width: max(3, geo.size.width * CGFloat(s.count) / CGFloat(maxCount)),
                                           height: 5)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(width: 64, height: 12)
                            Text("\(s.count)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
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
}
