#if os(macOS)
import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

/// Mac 统计仪表盘：顶部指标带 + 主趋势图 + 右侧分布，桌面比例而非手机长列表。
struct MacStatsDashboard: View {
    @EnvironmentObject var store: RecordingStore
    @ObservedObject private var theme = Theme.shared

    @State private var trendMode: TrendMode = .count
    @State private var range: StatsRange = .days(30)
    @State private var filter: StatsFilter?
    @State private var showCustomRange = false
    @State private var draftStart = Date()
    @State private var draftEnd = Date()

    private enum StatsRange: Equatable {
        case days(Int)
        case custom(start: Date, end: Date)
    }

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

    private var calendar: Calendar { Calendar.current }

    /// 范围最后一天（含当天）
    private var rangeEnd: Date {
        switch range {
        case .days:
            return calendar.startOfDay(for: Date())
        case .custom(_, let end):
            return calendar.startOfDay(for: end)
        }
    }

    /// 范围第一天
    private var rangeStart: Date {
        switch range {
        case .days(let n):
            return calendar.date(byAdding: .day, value: -(max(1, n) - 1), to: rangeEnd) ?? rangeEnd
        case .custom(let start, _):
            return calendar.startOfDay(for: start)
        }
    }

    private var rangeDays: Int {
        let days = calendar.dateComponents([.day], from: rangeStart, to: rangeEnd).day ?? 0
        return max(1, days + 1)
    }

    private var isCustomRange: Bool {
        if case .custom = range { return true }
        return false
    }

    private var rangeSubtitle: String {
        switch range {
        case .days(let n):
            return String(format: String(localized: "最近 %lld 天"), n)
        case .custom:
            return String(format: String(localized: "%@ – %@"),
                          rangeStart.formatted(.dateTime.year().month().day()),
                          rangeEnd.formatted(.dateTime.year().month().day()))
        }
    }

    /// 超过 92 天自动按周聚合，避免柱形过密
    private var trendUnit: Calendar.Component {
        rangeDays > 92 ? .weekOfYear : .day
    }

    /// 时间范围内的全部录音
    private var baseWindow: [RecordingStore.Recording] {
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: rangeEnd) ?? rangeEnd
        return store.recordings.filter { $0.createdAt >= rangeStart && $0.createdAt < endExclusive }
    }

    /// 应用主题 / 说话人筛选后的录音
    private var window: [RecordingStore.Recording] {
        guard let filter else { return baseWindow }
        switch filter {
        case .tag(let tag):
            return baseWindow.filter { $0.tags.contains(tag) }
        case .speaker(let name):
            return baseWindow.filter { rec in
                rec.segments.contains { $0.speaker == name }
            }
        }
    }

    private func toggleFilter(_ f: StatsFilter) {
        withAnimation(.easeOut(duration: 0.15)) {
            filter = filter == f ? nil : f
        }
    }

    private var totalDuration: TimeInterval {
        window.reduce(0) { $0 + $1.duration }
    }

    private var totalWords: Int {
        window.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
    }

    private var transcribedCount: Int {
        window.filter { !($0.transcript?.isEmpty ?? true) }.count
    }

    private var totalBytes: Int64 {
        window.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.cardBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if filter != nil { filterBar }
                    metricsBand
                    HStack(alignment: .top, spacing: 16) {
                        trendCard
                        VStack(spacing: 16) {
                            tagCard
                            speakerCard
                            storageCard
                            MacCloudStatusView()
                                .environmentObject(store)
                        }
                        .frame(width: 300)
                    }
                    hourHeatmap
                }
                .padding(20)
            }
        }
        .onAppear {
            if CommandLine.arguments.contains("--demo-custom-range") {
                let end = calendar.startOfDay(for: Date())
                let start = calendar.date(byAdding: .day, value: -6, to: end) ?? end
                range = .custom(start: start, end: end)
            } else if CommandLine.arguments.contains("--demo-custom-range-long") {
                let end = calendar.startOfDay(for: Date())
                let start = calendar.date(byAdding: .day, value: -200, to: end) ?? end
                range = .custom(start: start, end: end)
            }
        }
    }

    // MARK: - 导出

    /// 用独立排版的导出卡片渲染 PNG，避免直接截屏带上窗口边框
    private func exportImage() {
        let card = MacStatsExportCard(recordings: window,
                                      allRecordings: baseWindow,
                                      filterLabel: filter?.label,
                                      rangeDays: rangeDays,
                                      trendMode: trendMode.rawValue,
                                      rangeLabel: rangeSubtitle,
                                      externalTrendPoints: trendPoints.map {
                                          StatsExportTrendPoint(date: $0.date,
                                                                value: trendMode == .count ? $0.count : $0.minutes)
                                      },
                                      isLight: theme.isLight,
                                      accent: theme.accent)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0

        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.png]
        panel.nameFieldStringValue = "录音统计-\(Date().formatted(.dateTime.year().month().day())).png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? png.write(to: url)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("统计")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.text())
                HStack(spacing: 5) {
                    Text(rangeSubtitle)
                    Text("·")
                    Text("仅存本机")
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.42))
            }

            Spacer(minLength: 12)

            if store.streak > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "flame")
                        .font(.system(size: 10, weight: .medium))
                    Text("\(store.streak) 天连续")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                }
                .foregroundStyle(Theme.text(0.45))
            }

            Button {
                exportImage()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 10, weight: .semibold))
                    Text("导出图片")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(Theme.text(0.55))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Theme.surface(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("把统计导出为 PNG 图片")

            rangePicker
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var rangePicker: some View {
        HStack(spacing: 2) {
            ForEach([7, 30, 90], id: \.self) { days in
                let on = range == .days(days)
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { range = .days(days) }
                } label: {
                    Text(String(format: String(localized: "%lld 天"), days))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(on ? theme.accent : Theme.text(0.45))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(on ? theme.accent.opacity(0.12) : .clear,
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Rectangle()
                .fill(Theme.cardBorder)
                .frame(width: 1, height: 12)

            Button {
                openCustomRange()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "calendar")
                        .font(.system(size: 9, weight: .medium))
                    Text("自定义")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(isCustomRange ? theme.accent : Theme.text(0.45))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(isCustomRange ? theme.accent.opacity(0.12) : .clear,
                            in: Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showCustomRange, arrowEdge: .bottom) {
                customRangeEditor
            }
        }
        .padding(2)
        .background(Theme.surface(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
    }

    private var customRangeEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自定义时间范围")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text())

            DatePicker("开始日期", selection: $draftStart, displayedComponents: .date)
                .font(.system(size: 11))
            DatePicker("结束日期", selection: $draftEnd, displayedComponents: .date)
                .font(.system(size: 11))

            if draftStart > draftEnd {
                Text("开始日期需早于结束日期")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("取消") { showCustomRange = false }
                    .keyboardShortcut(.cancelAction)
                Button("应用") { applyCustomRange() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draftStart > draftEnd)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func openCustomRange() {
        if case .custom(let start, let end) = range {
            draftStart = start
            draftEnd = end
        } else {
            draftEnd = calendar.startOfDay(for: Date())
            draftStart = calendar.date(byAdding: .day, value: -29, to: draftEnd) ?? draftEnd
        }
        showCustomRange = true
    }

    private func applyCustomRange() {
        let start = calendar.startOfDay(for: draftStart)
        let end = calendar.startOfDay(for: draftEnd)
        guard start <= end else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            range = .custom(start: start, end: end)
        }
        showCustomRange = false
    }

    // MARK: - 筛选条

    @ViewBuilder
    private var filterBar: some View {
        if let filter {
            HStack(spacing: 8) {
                Image(systemName: filter.icon)
                    .font(.system(size: 10, weight: .semibold))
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
                            .font(.system(size: 8, weight: .bold))
                        Text("清除筛选")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(theme.accent.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.2), lineWidth: 1)
            )
        }
    }

    // MARK: - 指标带

    private var metricsBand: some View {
        HStack(spacing: 0) {
            metric("\(window.count)", "条录音")
            divider
            metric(formatDuration(totalDuration), "总时长", mono: true)
            divider
            metric("\(totalWords)", "总字数", mono: true)
            divider
            metric("\(transcribedCount)/\(window.count)", "已转写", mono: true)
            divider
            metric(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file),
                   "占用", mono: true)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.cardBorder)
            .frame(width: 1, height: 30)
    }

    private func metric(_ value: String, _ label: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .semibold,
                              design: mono ? .monospaced : .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.text())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(LocalizedStringKey(label))
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.38))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
    }

    // MARK: - 主趋势图

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("录音趋势")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.8))
                    Text(trendUnit == .day ? "按天统计" : "按周统计")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.32))
                }
                Spacer(minLength: 8)
                modePicker
            }

            Chart(trendPoints, id: \.date) { point in
                if trendMode == .count {
                    BarMark(
                        x: .value("日期", point.date, unit: trendUnit),
                        y: .value("条数", point.count)
                    )
                    .foregroundStyle(theme.accent.opacity(point.date >= today ? 0.85 : 0.45))
                    .cornerRadius(2)
                } else {
                    BarMark(
                        x: .value("日期", point.date, unit: trendUnit),
                        y: .value("分钟", point.minutes)
                    )
                    .foregroundStyle(theme.accent.opacity(point.date >= today ? 0.85 : 0.45))
                    .cornerRadius(2)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: trendUnit, count: max(1, trendPoints.count / 6))) { _ in
                    AxisGridLine().foregroundStyle(Theme.cardBorder)
                    AxisValueLabel(format: .dateTime.month().day())
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.text(0.35))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Theme.cardBorder)
                    AxisValueLabel()
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.text(0.3))
                }
            }
            .frame(minHeight: 220, maxHeight: .infinity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    private var today: Date {
        Calendar.current.startOfDay(for: Date())
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(TrendMode.allCases) { m in
                let on = trendMode == m
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { trendMode = m }
                } label: {
                    Text(m.title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(on ? theme.accent : Theme.text(0.45))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(on ? theme.accent.opacity(0.12) : .clear,
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.surface(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
    }

    private struct TrendPoint {
        let date: Date
        let count: Int
        let minutes: Int
    }

    private var trendPoints: [TrendPoint] {
        let cal = Calendar.current
        let endExclusive = cal.date(byAdding: .day, value: 1, to: rangeEnd) ?? rangeEnd
        var points: [TrendPoint] = []

        if trendUnit == .day {
            var day = rangeStart
            while day < endExclusive {
                let next = cal.date(byAdding: .day, value: 1, to: day) ?? endExclusive
                let items = window.filter { $0.createdAt >= day && $0.createdAt < next }
                let total = items.reduce(0.0) { $0 + $1.duration }
                points.append(TrendPoint(date: day,
                                         count: items.count,
                                         minutes: Int((total / 60).rounded())))
                day = next
            }
        } else {
            var weekStart = cal.dateInterval(of: .weekOfYear, for: rangeStart)?.start ?? rangeStart
            while weekStart < endExclusive {
                let next = cal.date(byAdding: .weekOfYear, value: 1, to: weekStart) ?? endExclusive
                let bucketStart = max(weekStart, rangeStart)
                let bucketEnd = min(next, endExclusive)
                let items = window.filter { $0.createdAt >= bucketStart && $0.createdAt < bucketEnd }
                let total = items.reduce(0.0) { $0 + $1.duration }
                points.append(TrendPoint(date: weekStart,
                                         count: items.count,
                                         minutes: Int((total / 60).rounded())))
                weekStart = next
            }
        }
        return points
    }

    // MARK: - 活跃热力图

    /// 一周 × 24 小时的录音分布：横轴小时，纵轴星期
    private var heatmap: [[Int]] {
        var grid = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        let cal = Calendar.current
        for rec in window {
            let weekday = cal.component(.weekday, from: rec.createdAt) - 1
            let hour = cal.component(.hour, from: rec.createdAt)
            guard (0..<7).contains(weekday), (0..<24).contains(hour) else { continue }
            grid[weekday][hour] += 1
        }
        return grid
    }

    private var hourHeatmap: some View {
        let grid = heatmap
        let peak = max(grid.flatMap { $0 }.max() ?? 0, 1)
        let weekdays = ["日", "一", "二", "三", "四", "五", "六"]

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("活跃时段")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.8))
                    Text("按星期与小时统计")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.32))
                }
                Spacer(minLength: 8)
                HStack(spacing: 3) {
                    Text("少")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.text(0.3))
                    ForEach(1...4, id: \.self) { step in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(theme.accent.opacity(Double(step) * 0.22))
                            .frame(width: 8, height: 8)
                    }
                    Text("多")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.text(0.3))
                }
            }

            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    Color.clear.frame(width: 18, height: 10)
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hour % 6 == 0 ? "\(hour)" : "")
                            .font(.system(size: 7, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.28))
                            .frame(maxWidth: .infinity)
                    }
                }

                ForEach(0..<7, id: \.self) { day in
                    HStack(spacing: 3) {
                        Text(LocalizedStringKey(weekdays[day]))
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(Theme.text(0.32))
                            .frame(width: 18, alignment: .leading)
                        ForEach(0..<24, id: \.self) { hour in
                            let value = grid[day][hour]
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(value == 0
                                      ? Theme.surface(0.05)
                                      : theme.accent.opacity(0.18 + 0.62 * Double(value) / Double(peak)))
                                .frame(maxWidth: .infinity)
                                .frame(height: 14)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - 主题分布

    private var tagCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("主题分布")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.8))
                    Text("点击标签筛选")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.3))
                }
                Spacer(minLength: 4)
                Text("\(tagStats.count) 个标签")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.3))
            }

            if tagStats.isEmpty {
                Text("还没有标签 · 试试「自动分主题」")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
            } else {
                let peak = max(tagStats.first?.count ?? 1, 1)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tagStats.prefix(7), id: \.name) { item in
                        let active = filter == .tag(item.name)
                        Button {
                            toggleFilter(.tag(item.name))
                        } label: {
                            HStack(spacing: 8) {
                                Text(item.name)
                                    .font(.system(size: 10, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.65))
                                    .lineLimit(1)
                                    .frame(width: 78, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.surface(0.06))
                                        Capsule()
                                            .fill(theme.accent.opacity(active ? 0.9 : 0.6))
                                            .frame(width: max(3, geo.size.width * CGFloat(item.count) / CGFloat(peak)))
                                    }
                                }
                                .frame(height: 5)
                                Text("\(item.count)")
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.4))
                                    .frame(width: 18, alignment: .trailing)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(active ? theme.accent.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(active ? "取消筛选" : "按这个标签筛选")
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    private var tagStats: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for rec in baseWindow {
            for tag in rec.tags { counts[tag, default: 0] += 1 }
        }
        return counts.sorted {
            $0.value == $1.value
                ? $0.key.localizedStandardCompare($1.key) == .orderedAscending
                : $0.value > $1.value
        }.map { (name: $0.key, count: $0.value) }
    }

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

    // MARK: - 说话人分布

    private var speakerCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("说话人分布")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.8))
                    Text("点击说话人筛选")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.3))
                }
                Spacer(minLength: 4)
                Text("\(speakerStats.count) 人")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.3))
            }

            if speakerStats.isEmpty {
                Text("还没有说话人分段")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(speakerStats.prefix(5).enumerated()), id: \.element.name) { index, item in
                        let active = filter == .speaker(item.name)
                        Button {
                            toggleFilter(.speaker(item.name))
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(MarkerPalette.color(at: index % MarkerPalette.names.count))
                                    .frame(width: 6, height: 6)
                                Text(item.name)
                                    .font(.system(size: 10, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.65))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(item.count) 条")
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .foregroundStyle(active ? theme.accent : Theme.text(0.4))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(active ? theme.accent.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(active ? "取消筛选" : "按这个说话人筛选")
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - 存储

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("存储")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.8))

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.text(0.35))
                Text(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text())
            }

            Text(store.isInICloudDrive ? "iCloud Drive" : "本机存储")
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.32))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }
}
#endif
