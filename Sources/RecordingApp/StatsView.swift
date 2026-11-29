import SwiftUI
import Charts

/// 2.0 统计仪表盘
struct StatsView: View {
    @EnvironmentObject var store: RecordingStore
    @ObservedObject private var theme = Theme.shared
    /// 趋势图口径：条数 / 时长
    @State private var trendMode: TrendMode = .count
    /// 主题 / 说话人联动筛选
    @State private var filter: StatsFilter?
    /// 统计区间（天）
    @State private var rangeDays: Int = 30
    /// 待分享的报表文件
    @State private var shareURL: URL?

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

    /// 统计区间（rangeDays 天，含今天）的全部录音
    private var baseWindow: [RecordingStore.Recording] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.startOfDay(for: cal.date(byAdding: .day, value: -(rangeDays - 1), to: today) ?? today)
        let endExclusive = cal.date(byAdding: .day, value: 1, to: today) ?? today
        return StatsAggregation.window(recordings: store.recordings,
                                       start: start, end: endExclusive, filter: nil)
    }

    /// 应用主题 / 说话人筛选后的录音
    private var window: [RecordingStore.Recording] {
        guard let filter else { return baseWindow }
        return baseWindow.filter { StatsAggregation.matches($0, filter: filter) }
    }

    /// 导出 HTML 报表（当前统计区间）
    private func exportReport() {
        let cal = Calendar.current
        let end = cal.startOfDay(for: Date())
        let endExclusive = cal.date(byAdding: .day, value: 1, to: end) ?? end
        let start = cal.startOfDay(for: cal.date(byAdding: .day, value: -(rangeDays - 1), to: end) ?? end)
        let html = StatsReportExporter.html(recordings: store.recordings,
                                            start: start, end: endExclusive,
                                            title: "录音 \(rangeDays) 天报")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("录音-\(rangeDays)天报-\(Int(Date().timeIntervalSince1970)).html")
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            #if os(macOS)
            ExportHelper.reveal(url)
            #else
            shareURL = url
            #endif
        } catch {
            // 静默失败：临时目录写入几乎不会失败
        }
    }

    private func toggleFilter(_ f: StatsFilter) {
        withAnimation(.easeOut(duration: 0.15)) {
            filter = filter == f ? nil : f
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                rangeBar
                if filter != nil { filterBar }
                summaryCard
                dailyTrend
                tagDistribution
                speakerDistribution
                storageCard
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .sheet(item: Binding(
            get: { shareURL.map(ShareableURL.init) },
            set: { shareURL = $0?.url })) { shared in
            ShareSheetView(items: [shared.url])
        }
        .onAppear {
            // 开发预览：--demo-stats-tag / --demo-stats-speaker 预置筛选
            if CommandLine.arguments.contains("--demo-stats-tag") {
                filter = .tag("方言识别")
            } else if CommandLine.arguments.contains("--demo-stats-speaker") {
                filter = .speaker("说话人1")
            }
        }
    }

    // MARK: - 区间切换
    private var rangeBar: some View {
        HStack(spacing: 6) {
            ForEach([7, 30, 90], id: \.self) { d in
                let selected = rangeDays == d
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { rangeDays = d }
                } label: {
                    Text("\(d) 天")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? theme.accent : Theme.text(0.6))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(selected ? theme.accent.opacity(0.14) : Theme.surface(0.05)))
                        .overlay(Capsule().strokeBorder(selected ? theme.accent.opacity(0.3) : Theme.hairline,
                                                        lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
    }

    // MARK: - 头部
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("统计")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text())
                HStack(spacing: 5) {
                    Text("最近 \(rangeDays) 天")
                    Text("·")
                    Text("仅存本机")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.45))
            }
            Spacer()
            Button {
                exportReport()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text(0.55))
            }
            .buttonStyle(.plain)
            .help("导出 HTML 周报")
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

    // MARK: - 筛选条

    @ViewBuilder
    private var filterBar: some View {
        if let filter {
            HStack(spacing: 8) {
                Image(systemName: filter.icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(String(format: String(localized: "已筛选：%@"), filter.label))
                    .font(.system(size: 11, weight: .medium))
                Text(String(format: String(localized: "%lld 条"), window.count))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.4))
                Spacer(minLength: 8)
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { self.filter = nil }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                        Text("清除筛选")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(theme.accent.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.2), lineWidth: 1)
            )
        }
    }

    // MARK: - 总览
    private var summaryCard: some View {
        let totalDur = window.reduce(0.0) { $0 + $1.duration }
        let totalWords = window.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
        let transcribed = window.filter { !($0.transcript?.isEmpty ?? true) }.count
        let count = window.count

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
                if let latest = window.first {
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

    // MARK: - 趋势图（条数/时长切换；>45 天自动按周聚合，可读性优先）

    /// 趋势桶：统一形态（label / count / minutes / isToday）
    private struct TrendBucket: Identifiable {
        let id = UUID()
        let label: String
        let count: Int
        let minutes: Int
        let isToday: Bool
    }

    /// 区间 ≤45 天逐日；更长自动按周聚合（90 天逐日会有 90 根柱，x 轴糊成一团）
    private var trendBuckets: [TrendBucket] {
        let cal = Calendar.current
        if rangeDays <= 45 {
            return StatsAggregation.lastDays(recordings: window, days: rangeDays, now: Date()).map {
                TrendBucket(label: $0.label, count: $0.count, minutes: $0.minutes, isToday: $0.isToday)
            }
        }
        let today = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: 1, to: today) ?? today
        let start = cal.startOfDay(for: cal.date(byAdding: .day, value: -(rangeDays - 1), to: today) ?? today)
        let fmt = DateFormatter()
        fmt.dateFormat = "M/d"
        return StatsAggregation.trend(recordings: window, start: start, end: end,
                                      unit: .week, calendar: cal).map {
            TrendBucket(label: fmt.string(from: $0.date), count: $0.count,
                        minutes: $0.minutes, isToday: false)
        }
    }

    private var dailyTrend: some View {
        let data = trendBuckets
        let totalCount = data.reduce(0) { $0 + $1.count }
        let totalMinutes = data.reduce(0) { $0 + $1.minutes }
        // 不标第一天，避免贴左边缘被截断
        let labelValues = stride(from: 7, to: data.count, by: 7).map { data[$0].label }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("录音趋势")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.text(0.7))
                        if rangeDays > 45 {
                            Text("按周聚合")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Theme.text(0.4))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Theme.surface(0.07), in: Capsule())
                        }
                    }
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
        // 委托共享聚合模块（与 Mac 端同源）
        let days = StatsAggregation.lastDays(recordings: window, days: rangeDays, now: Date())
        return days.map {
            DayStat(label: $0.label, count: $0.count, minutes: $0.minutes, isToday: $0.isToday)
        }
    }

    // MARK: - 标签分布

    private var tagDistribution: some View {
        // 委托共享聚合模块（频次降序）；此处额外按名称稳定排序
        let counts = StatsAggregation.tagDistribution(recordings: baseWindow, topN: Int.max)
            .sorted {
                $0.count == $1.count
                    ? $0.tag.localizedStandardCompare($1.tag) == .orderedAscending
                    : $0.count > $1.count
            }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("主题分布")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.7))
                    Text("点击标签筛选")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.32))
                }
                Spacer()
                if !counts.isEmpty {
                    Text("\(counts.count) 个标签")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.text(0.35))
                }
            }

            if counts.isEmpty {
                Text("还没有标签 · 试试「自动分主题」")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.3))
            } else {
                let maxCount = max(counts.first?.1 ?? 1, 1)
                VStack(spacing: 4) {
                    ForEach(counts.prefix(8), id: \.0) { tag, count in
                        let active = filter == .tag(tag)
                        Button {
                            toggleFilter(.tag(tag))
                        } label: {
                            HStack(spacing: 10) {
                                Text(tag)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.8))
                                    .frame(width: 88, alignment: .leading)
                                    .lineLimit(1)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.surface(0.055))
                                        Capsule()
                                            .fill(theme.accent.opacity(active ? 0.95 : 0.78))
                                            .frame(width: max(4, geo.size.width * CGFloat(count) / CGFloat(maxCount)))
                                    }
                                }
                                .frame(height: 6)
                                Text("\(count)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.5))
                                    .frame(width: 24, alignment: .trailing)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(active ? theme.accent.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 12)
    }

    // MARK: - 说话人分布

    private var speakerStats: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for rec in baseWindow {
            let names = Set(rec.segments.compactMap { $0.speaker }.filter { !$0.isEmpty })
            for name in names { counts[name, default: 0] += 1 }
        }
        return counts.sorted {
            $0.value == $1.value
                ? $0.key.localizedStandardCompare($1.key) == .orderedAscending
                : $0.value > $1.value
        }.map { (name: $0.key, count: $0.value) }
    }

    private var speakerDistribution: some View {
        let stats = speakerStats
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("说话人分布")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.7))
                    Text("点击说话人筛选")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.32))
                }
                Spacer()
                if !stats.isEmpty {
                    Text("\(stats.count) 人")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.text(0.35))
                }
            }

            if stats.isEmpty {
                Text("还没有说话人分段")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.3))
            } else {
                VStack(spacing: 4) {
                    ForEach(stats.prefix(6), id: \.name) { item in
                        let active = filter == .speaker(item.name)
                        let colorIndex = store.allSpeakers.firstIndex(of: item.name) ?? 0
                        Button {
                            toggleFilter(.speaker(item.name))
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(MarkerPalette.color(at: colorIndex % MarkerPalette.names.count))
                                    .frame(width: 7, height: 7)
                                Text(item.name)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.8))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(item.count) 条")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.5))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(active ? theme.accent.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
        // 存储卡片展示整库占用，不随统计筛选变化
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

/// URL 的 Identifiable 包装（sheet item 用）
struct ShareableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// 分享面板包装：iOS 用 UIActivityViewController，macOS 用占位（mac 走 reveal）
#if os(iOS)
import UIKit

struct ShareSheetView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
#else
struct ShareSheetView: View {
    let items: [Any]
    var body: some View { EmptyView() }
}
#endif
