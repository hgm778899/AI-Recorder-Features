import SwiftUI
import Charts

/// 2.0 统计仪表盘
struct StatsView: View {
    @EnvironmentObject var store: RecordingStore
    @ObservedObject private var theme = Theme.shared
    /// 趋势图口径：条数 / 时长
    @State private var trendMode: TrendMode = .count

    private enum TrendMode: String, CaseIterable, Identifiable {
        case count, duration
        var id: String { rawValue }
        var title: String {
            switch self {
            case .count: return String(localized: "条数")
            case .duration: return String(localized: "时长")
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                summaryCard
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
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("统计")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text())
                HStack(spacing: 5) {
                    Text("最近 30 天")
                    Text("·")
                    Text("仅存本机")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.45))
            }
            Spacer()
            if store.streak > 0 {
                // 连续天数：安静的文字 + 一个线形图标，不做发光徽章
                HStack(spacing: 4) {
                    Image(systemName: "flame")
                        .font(.system(size: 10, weight: .medium))
                    Text("\(store.streak) 天连续")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                }
                .foregroundStyle(Theme.text(0.55))
            }
        }
        .padding(.top, 12)
    }

    // MARK: - 总览
    private var summaryCard: some View {
        let totalDur = store.recordings.reduce(0.0) { $0 + $1.duration }
        let totalWords = store.recordings.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
        let transcribed = store.recordings.filter { !($0.transcript?.isEmpty ?? true) }.count
        let count = store.recordings.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(count)")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text())
                Text("条录音")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text(0.45))
                Spacer(minLength: 4)
                if let latest = store.recordings.first {
                    HStack(spacing: 4) {
                        Text("最近一次")
                        Text(latest.createdAt, format: .relative(presentation: .named))
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.35))
                    .lineLimit(1)
                }
            }

            Rectangle()
                .fill(Theme.cardBorder)
                .frame(height: 1)

            HStack(spacing: 14) {
                metric("总时长", totalDurationText(totalDur))
                divider
                metric("总字数", totalWords > 9999 ? "\(totalWords / 1000)k" : "\(totalWords)")
                divider
                metric("已转写", "\(transcribed)/\(count)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 12)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.cardBorder)
            .frame(width: 1, height: 26)
    }

    /// 总量用 H:MM:SS，单条仍用 MM:SS，保持等宽时间码这一签名
    private func totalDurationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 10))
                .foregroundStyle(Theme.text(0.4))
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 每日趋势（最近 30 天，可切换条数 / 时长）
    private var dailyTrend: some View {
        let data = last30Days()
        let totalCount = data.reduce(0) { $0 + $1.count }
        let totalMinutes = data.reduce(0) { $0 + $1.minutes }
        // 不标第一天，避免贴左边缘被截断
        let labelValues = stride(from: 7, to: data.count, by: 7).map { data[$0].label }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("录音趋势")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.7))
                    Text(trendMode == .count
                         ? String(localized: "共 \(totalCount) 条录音")
                         : String(localized: "共录音 \(totalMinutes) 分钟"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.4))
                }
                Spacer()
                trendSwitch
            }

            if data.allSatisfy({ $0.count == 0 }) {
                Text("暂无数据")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.3))
                    .frame(maxWidth: .infinity, minHeight: 72)
            } else {
                Chart(data) { item in
                    BarMark(
                        x: .value("日期", item.label),
                        y: .value(trendMode == .count ? "条数" : "分钟",
                                  trendMode == .count ? item.count : item.minutes)
                    )
                    .foregroundStyle(item.isToday
                                     ? theme.accent
                                     : theme.accent.opacity(trendMode == .count ? 0.55 : 0.4))
                    .cornerRadius(2)
                }
                .chartXAxis {
                    AxisMarks(values: labelValues) { _ in
                        AxisValueLabel()
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.text(0.3))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisValueLabel {
                            if let n = value.as(Double.self) {
                                Text(trendMode == .count
                                     ? "\(Int(n))"
                                     : "\(Int(n))分")
                            }
                        }
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.text(0.3))
                        AxisGridLine()
                            .foregroundStyle(Theme.text(0.06))
                    }
                }
                .frame(height: 132)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 12)
    }

    /// 条数 / 时长切换：淡色药丸，和全站选中态一致
    private var trendSwitch: some View {
        HStack(spacing: 2) {
            ForEach(TrendMode.allCases) { mode in
                let on = trendMode == mode
                Button {
                    trendMode = mode
                } label: {
                    Text(mode.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? theme.accent : Theme.text(0.45))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(on ? theme.accent.opacity(0.14) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected, .isButton] : [.isButton])
            }
        }
        .padding(2)
        .background(Theme.surface(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: trendMode)
    }

    private struct DayStat: Identifiable {
        let id = UUID()
        let label: String
        let count: Int
        /// 当天录音总时长（分钟，四舍五入）
        let minutes: Int
        let isToday: Bool
    }

    private func last30Days() -> [DayStat] {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.dateFormat = "M/d"
        var result: [DayStat] = []
        for offset in (0..<30).reversed() {
            guard let day = cal.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            let sameDay = store.recordings.filter { cal.isDate($0.createdAt, inSameDayAs: day) }
            let count = sameDay.count
            let seconds = sameDay.reduce(0.0) { $0 + $1.duration }
            result.append(DayStat(label: fmt.string(from: day),
                                  count: count,
                                  minutes: Int((seconds / 60).rounded()),
                                  isToday: cal.isDateInToday(day)))
        }
        return result
    }

    // MARK: - 标签分布
    private var tagDistribution: some View {
        let tags = store.allTags
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("主题分布")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.7))
                Spacer()
                if !tags.isEmpty {
                    Text("\(tags.count) 个标签")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.text(0.35))
                }
            }

            if tags.isEmpty {
                Text("还没有标签 · 试试「自动分主题」")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.3))
            } else {
                let counts = tags.map { tag in
                    (tag, store.recordings.filter { $0.tags.contains(tag) }.count)
                }.sorted { $0.1 > $1.1 }
                let maxCount = max(counts.first?.1 ?? 1, 1)

                VStack(spacing: 10) {
                    ForEach(counts.prefix(8), id: \.0) { tag, count in
                        HStack(spacing: 10) {
                            Text(tag)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.text(0.8))
                                .frame(width: 88, alignment: .leading)
                                .lineLimit(1)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.surface(0.055))
                                    Capsule()
                                        .fill(theme.accent.opacity(0.78))
                                        .frame(width: max(4, geo.size.width * CGFloat(count) / CGFloat(maxCount)))
                                }
                            }
                            .frame(height: 6)
                            Text("\(count)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.text(0.5))
                                .frame(width: 24, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 12)
    }

    // MARK: - 存储
    private var storageCard: some View {
        let totalSize = store.recordings.reduce(Int64(0)) { $0 + $1.byteSize }
        let trashSize = store.trash.reduce(Int64(0)) { $0 + $1.byteSize }
        return HStack(spacing: 12) {
            Image(systemName: "internaldrive")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.text(0.45))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("存储占用")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text(0.5))
                Text(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 12)
    }
}
