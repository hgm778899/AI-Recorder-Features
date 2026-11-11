import SwiftUI
import Charts

/// 2.0 统计仪表盘
struct StatsView: View {
    @EnvironmentObject var store: RecordingStore

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                overviewCards
                dailyTrend
                tagDistribution
                storageCard
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    // MARK: - 头部
    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("统计")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.text())
                Text("你的录音全景")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.45))
            }
            Spacer()
            if store.streak > 0 {
                HStack(spacing: 4) {
                    Text("🔥")
                    Text("\(store.streak) 天连续")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12), in: Capsule())
            }
        }
        .padding(.top, 12)
    }

    // MARK: - 总览卡片
    private var overviewCards: some View {
        let totalDur = store.recordings.reduce(0.0) { $0 + $1.duration }
        let totalWords = store.recordings.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
        let transcribed = store.recordings.filter { !($0.transcript?.isEmpty ?? true) }.count

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                statCard(icon: "mic.fill", color: Theme.shared.accent,
                         value: "\(store.recordings.count)", unit: "条录音")
                statCard(icon: "clock.fill", color: .cyan,
                         value: formatDuration(totalDur), unit: "总时长")
            }
            HStack(spacing: 10) {
                statCard(icon: "text.quote", color: .purple,
                         value: "\(totalWords)", unit: "总字数")
                statCard(icon: "checkmark.seal.fill", color: .green,
                         value: "\(transcribed)/\(store.recordings.count)", unit: "已转写")
            }
        }
    }

    private func statCard(icon: String, color: Color, value: String, unit: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(color)
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(LocalizedStringKey(unit))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.text(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glass(radius: 18)
    }

    // MARK: - 每日趋势（最近 30 天）
    private var dailyTrend: some View {
        let data = last30Days()
        return VStack(alignment: .leading, spacing: 10) {
            Text("最近 30 天")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.6))

            if data.allSatisfy({ $0.count == 0 }) {
                Text("暂无数据")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.3))
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Chart(data) { item in
                    BarMark(
                        x: .value("日期", item.label),
                        y: .value("条数", item.count)
                    )
                    .foregroundStyle(
                        LinearGradient(colors: [Theme.shared.accent, Theme.shared.accent2],
                                       startPoint: .bottom, endPoint: .top)
                    )
                    .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: 7)) { _ in
                        AxisValueLabel()
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.text(0.3))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisValueLabel()
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.text(0.3))
                        AxisGridLine()
                            .foregroundStyle(Theme.text(0.06))
                    }
                }
                .frame(height: 120)
            }
        }
        .padding(16)
        .glass(radius: 18)
    }

    private struct DayCount: Identifiable {
        let id = UUID()
        let label: String
        let count: Int
    }

    private func last30Days() -> [DayCount] {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.dateFormat = "M/d"
        var result: [DayCount] = []
        for offset in (0..<30).reversed() {
            guard let day = cal.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            let count = store.recordings.filter { cal.isDate($0.createdAt, inSameDayAs: day) }.count
            result.append(DayCount(label: fmt.string(from: day), count: count))
        }
        return result
    }

    // MARK: - 标签分布
    private var tagDistribution: some View {
        let tags = store.allTags
        return VStack(alignment: .leading, spacing: 10) {
            Text("主题分布")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.6))

            if tags.isEmpty {
                Text("还没有标签 · 试试「自动分主题」")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.3))
            } else {
                let counts = tags.map { tag in
                    (tag, store.recordings.filter { $0.tags.contains(tag) }.count)
                }.sorted { $0.1 > $1.1 }
                let maxCount = max(counts.first?.1 ?? 1, 1)

                VStack(spacing: 6) {
                    ForEach(counts.prefix(8), id: \.0) { tag, count in
                        HStack(spacing: 8) {
                            Text(tag)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.text(0.8))
                                .frame(width: 80, alignment: .leading)
                                .lineLimit(1)
                            GeometryReader { geo in
                                Capsule()
                                    .fill(LinearGradient(colors: [Theme.shared.accent2.opacity(0.7), Theme.shared.accent.opacity(0.7)],
                                                         startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(4, geo.size.width * CGFloat(count) / CGFloat(maxCount)))
                            }
                            .frame(height: 8)
                            Text("\(count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.text(0.5))
                                .frame(width: 24, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(16)
        .glass(radius: 18)
    }

    // MARK: - 存储
    private var storageCard: some View {
        let totalSize = store.recordings.reduce(Int64(0)) { $0 + $1.byteSize }
        let trashSize = store.trash.reduce(Int64(0)) { $0 + $1.byteSize }
        return HStack(spacing: 12) {
            Image(systemName: "internaldrive")
                .font(.system(size: 18))
                .foregroundStyle(.cyan.opacity(0.8))
            VStack(alignment: .leading, spacing: 2) {
                Text("存储占用")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text(0.6))
                Text(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.text())
            }
            Spacer()
            if trashSize > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("回收站")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.35))
                    Text(ByteCountFormatter.string(fromByteCount: trashSize, countStyle: .file))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text(0.5))
                }
            }
        }
        .padding(16)
        .glass(radius: 18)
    }
}
