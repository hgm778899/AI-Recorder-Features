import WidgetKit
import SwiftUI
import Foundation

/// 录音小组件：数量 / 今日时长 / 近 7 天 / 最近录音，一键开始录音。
/// 数据通过 App Group UserDefaults 与主 App 共享；按钮通过 URL Scheme 唤起主 App。

enum WidgetShared {
    /// App Group 标识（与主 App、.entitlements 保持一致）
    static let suite = "group.com.nick.recordingapp"
    static let urlSchemeRecord = "recordingapp://record"
    static let urlSchemeOpen = "recordingapp://open"

    /// 主 App 里选择的主题色名（与 Theme 的 key 一致）
    private static let accentKey = "settings.themeAccent"

    /// 从 App Group 读取主题主色；读不到时回落到默认粉紫
    static var accent: Color {
        let name = UserDefaults(suiteName: suite)?.string(forKey: accentKey)
            ?? UserDefaults.standard.string(forKey: accentKey)
            ?? "pink"
        switch name {
        case "rose":     return Color(red: 0.96, green: 0.44, blue: 0.58)
        case "peach":    return Color(red: 1.00, green: 0.64, blue: 0.54)
        case "sunset":   return Color(red: 1.00, green: 0.46, blue: 0.30)
        case "lemon":    return Color(red: 0.93, green: 0.85, blue: 0.28)
        case "mint":     return Color(red: 0.30, green: 0.86, blue: 0.70)
        case "teal":     return Color(red: 0.12, green: 0.76, blue: 0.72)
        case "azure":    return Color(red: 0.20, green: 0.62, blue: 0.96)
        case "indigo":   return Color(red: 0.38, green: 0.36, blue: 0.92)
        case "lavender": return Color(red: 0.70, green: 0.56, blue: 0.99)
        case "slate":    return Color(red: 0.40, green: 0.51, blue: 0.76)
        default:         return Color(red: 1.0, green: 0.34, blue: 0.60)
        }
    }

    /// 卡片底色（跟随系统深浅色，中性底）
    static func page(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.055, green: 0.055, blue: 0.065)
                        : Color(red: 0.965, green: 0.965, blue: 0.972)
    }

    static func text(_ scheme: ColorScheme, _ opacity: Double = 1) -> Color {
        scheme == .dark ? Color.white.opacity(opacity)
                        : Color(red: 0.09, green: 0.09, blue: 0.11).opacity(opacity)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10)
                        : Color.black.opacity(0.08)
    }
}

struct RecordingWidgetEntry: TimelineEntry {
    let date: Date
    let recordingCount: Int
    let recentTitle: String
    let isRecording: Bool
    /// 最近几条录音标题
    let recentTitles: [String]
    /// 与 recentTitles 对应的时长（秒）
    let recentDurations: [Double]
    /// 与 recentTitles 对应的录制时间
    let recentDates: [Date]
    /// 今日录音时长（分钟）
    let todayMinutes: Int
    /// 最近 7 天录音时长（分钟）
    let weekMinutes: Int
    /// 最近 7 天录音条数
    let weekCount: Int
    /// 连续录音天数
    let streakDays: Int
    /// 最近 7 天每日时长（分钟），从 6 天前到今天
    let last7Days: [Int]
    /// 最近 7 天每日条数，从 6 天前到今天
    let last7DaysCounts: [Int]
    let isPaused: Bool
    let recordingStartedAt: Date?
    let currentDuration: Double
    /// 全部录音占用（字节）
    let totalBytes: Int64
}

extension RecordingWidgetEntry {
    /// 相册 / 组件库预览用的真实感数据，不写入用户状态
    static func preview(date: Date = Date()) -> RecordingWidgetEntry {
        RecordingWidgetEntry(
            date: date,
            recordingCount: 12,
            recentTitle: "产品评审会议记录",
            isRecording: false,
            recentTitles: [String(localized: "产品评审会议记录"),
                           String(localized: "方言词库讨论"),
                           String(localized: "转写准确率复盘")],
            recentDurations: [312, 188, 421],
            recentDates: [date.addingTimeInterval(-3600),
                          date.addingTimeInterval(-86_400),
                          date.addingTimeInterval(-172_800)],
            todayMinutes: 24,
            weekMinutes: 186,
            weekCount: 7,
            streakDays: 3,
            last7Days: [12, 0, 38, 18, 0, 54, 24],
            last7DaysCounts: [1, 0, 2, 1, 0, 2, 1],
            isPaused: false,
            recordingStartedAt: nil,
            currentDuration: 0,
            totalBytes: 84_000_000
        )
    }
}

struct RecordingWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecordingWidgetEntry {
        .preview()
    }

    func getSnapshot(in context: Context, completion: @escaping (RecordingWidgetEntry) -> Void) {
        completion(context.isPreview ? .preview() : readState())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecordingWidgetEntry>) -> Void) {
        completion(Timeline(entries: [readState()], policy: .never))
    }

    private func readState() -> RecordingWidgetEntry {
        #if DEBUG_WIDGET_PREVIEW
        // 设计预览：用编译条件注入真实感数据，不影响正式构建
        return .preview()
        #else
        let d = UserDefaults(suiteName: WidgetShared.suite)
        let last7 = d?.array(forKey: "last7Days")?
            .compactMap { ($0 as? NSNumber)?.intValue } ?? []
        let last7Counts = d?.array(forKey: "last7DaysCounts")?
            .compactMap { ($0 as? NSNumber)?.intValue } ?? []
        let recentDurations = d?.array(forKey: "recentDurations")?
            .compactMap { ($0 as? NSNumber)?.doubleValue } ?? []

        return RecordingWidgetEntry(
            date: Date(),
            recordingCount: d?.integer(forKey: "recordingCount") ?? 0,
            recentTitle: d?.string(forKey: "recentTitle") ?? "",
            isRecording: d?.bool(forKey: "isRecording") ?? false,
            recentTitles: d?.stringArray(forKey: "recentTitles") ?? [],
            recentDurations: recentDurations,
            recentDates: d?.array(forKey: "recentDates") as? [Date] ?? [],
            todayMinutes: d?.integer(forKey: "todayMinutes") ?? 0,
            weekMinutes: d?.integer(forKey: "weekMinutes") ?? 0,
            weekCount: d?.integer(forKey: "weekCount") ?? 0,
            streakDays: d?.integer(forKey: "streakDays") ?? 0,
            last7Days: last7.count == 7 ? last7 : Array(repeating: 0, count: 7),
            last7DaysCounts: last7Counts.count == 7 ? last7Counts : Array(repeating: 0, count: 7),
            isPaused: d?.bool(forKey: "isPaused") ?? false,
            recordingStartedAt: d?.object(forKey: "recordingStartedAt") as? Date,
            currentDuration: d?.double(forKey: "currentDuration") ?? 0,
            totalBytes: Int64(d?.integer(forKey: "totalBytes") ?? 0)
        )
        #endif
    }
}

struct RecordingWidgetView: View {
    var entry: RecordingWidgetProvider.Entry
    /// 尺寸族（测试时可注入，运行时由系统提供）
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var size: WidgetFamily { familyOverride ?? family }
    private var isSmall: Bool { size == .systemSmall }
    private var isLarge: Bool { size == .systemLarge }
    private var accent: Color { WidgetShared.accent }

    @ViewBuilder
    var body: some View {
        switch size {
        case .accessoryInline:
            inlineAccessory
        case .accessoryCircular:
            circularAccessory
        case .accessoryRectangular:
            rectangularAccessory
        default:
            fullWidget
        }
    }

    // MARK: - 桌面组件

    private var fullWidget: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if isSmall {
                smallBody
            } else if isLarge {
                largeBody
            } else {
                mediumBody
            }

            Spacer(minLength: 6)
            actionRow
        }
        .padding(isSmall ? 14 : 16)
        .containerBackground(for: .widget) {
            WidgetShared.page(scheme)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: entry.isRecording ? "record.circle.fill" : "waveform")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(entry.isRecording
                                 ? Color.red.opacity(0.9)
                                 : WidgetShared.text(scheme, 0.45))
            Text("AI录音")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(WidgetShared.text(scheme, 0.55))
            Spacer(minLength: 4)

            if entry.isRecording {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.red.opacity(0.85))
                        .frame(width: 4, height: 4)
                    Text(entry.isPaused ? LocalizedStringKey("已暂停") : LocalizedStringKey("录音中"))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(WidgetShared.text(scheme, 0.5))
                }
            } else if entry.streakDays > 0 {
                Text("连续 \(entry.streakDays) 天")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(WidgetShared.text(scheme, 0.35))
            }
        }
    }

    private var smallBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            if entry.isRecording {
                timerBlock(fontSize: 30)
            } else {
                countLine(fontSize: 30)
            }
            Text("今天 \(entry.todayMinutes) 分钟")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(WidgetShared.text(scheme, 0.4))
            latestLine
        }
        .padding(.top, 12)
    }

    private var mediumBody: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                if entry.isRecording {
                    timerBlock(fontSize: 32)
                } else {
                    countLine(fontSize: 32)
                }
                Text("今天 \(entry.todayMinutes) 分钟")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(WidgetShared.text(scheme, 0.4))
                latestLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            weekChart(height: 48)
                .frame(width: 140)
        }
        .padding(.top, 10)
    }

    private var largeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                if entry.isRecording {
                    timerBlock(fontSize: 36)
                } else {
                    countLine(fontSize: 36)
                }
                Spacer(minLength: 8)
                VStack(alignment: .leading, spacing: 5) {
                    metricCell("今天", entry.todayMinutes)
                    metricCell("近 7 天", entry.weekCount, unit: "条")
                }
            }

            weekChart(height: 64, caption: "7 天趋势", showTotal: false)

            if !recentRows.isEmpty {
                Rectangle()
                    .fill(WidgetShared.hairline(scheme))
                    .frame(height: 1)
                HStack(spacing: 4) {
                    Text("最近录音")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(WidgetShared.text(scheme, 0.4))
                    Spacer(minLength: 4)
                    Text("\(recentRows.count) 条")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(WidgetShared.text(scheme, 0.3))
                }
                recentList
            }

            if entry.totalBytes > 0 {
                Rectangle()
                    .fill(WidgetShared.hairline(scheme))
                    .frame(height: 1)
                HStack(spacing: 4) {
                    Text("存储")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(WidgetShared.text(scheme, 0.35))
                    Spacer(minLength: 4)
                    Text(ByteCountFormatter.string(fromByteCount: entry.totalBytes, countStyle: .file))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(WidgetShared.text(scheme, 0.3))
                }
            }
        }
        .padding(.top, 10)
    }

    // MARK: - 数字 / 计时

    private func countLine(fontSize: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(entry.recordingCount)")
                .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(WidgetShared.text(scheme))
            Text("条录音")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(WidgetShared.text(scheme, 0.42))
        }
    }

    private func timerBlock(fontSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let start = entry.recordingStartedAt, !entry.isPaused {
                Text(timerInterval: start...Date.distantFuture,
                     pauseTime: nil,
                     countsDown: false,
                     showsHours: false)
                    .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(WidgetShared.text(scheme))
            } else {
                Text(durationText(entry.currentDuration))
                    .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(WidgetShared.text(scheme, entry.isPaused ? 0.45 : 1))
            }
            Text(entry.isPaused ? LocalizedStringKey("已暂停") : LocalizedStringKey("录音中"))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(WidgetShared.text(scheme, 0.38))
        }
    }

    @ViewBuilder
    private var latestLine: some View {
        if let latest = entry.recentDurations.first {
            HStack(spacing: 4) {
                Text("最近")
                Text(verbatim: durationText(latest))
                    .monospacedDigit()
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(WidgetShared.text(scheme, scheme == .dark ? 0.3 : 0.42))
        }
    }

    private func durationText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%02d:%02d", m, s)
    }

    // MARK: - 统计 / 7 天

    private func metricCell(_ label: LocalizedStringKey, _ value: Int,
                            unit: LocalizedStringKey = "分钟") -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(WidgetShared.text(scheme, 0.38))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(value)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(WidgetShared.text(scheme, 0.85))
                Text(unit)
                    .font(.system(size: 9))
                    .foregroundStyle(WidgetShared.text(scheme, 0.38))
            }
        }
    }

    private func weekChart(height: CGFloat,
                           caption: LocalizedStringKey = "近 7 天",
                           showTotal: Bool = true) -> some View {
        let values = entry.last7DaysCounts.count == 7
            ? entry.last7DaysCounts
            : Array(repeating: 0, count: 7)
        let peak = max(values.max() ?? 0, 1)
        let hasData = values.contains { $0 > 0 }
        let total = values.reduce(0, +)
        let barWidth: CGFloat = isLarge ? 9 : 7

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(caption)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(WidgetShared.text(scheme, 0.4))
                Spacer(minLength: 4)
                if showTotal {
                    Text("\(total) 条")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(WidgetShared.text(scheme, scheme == .dark ? 0.3 : 0.4))
                }
            }

            if hasData {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(index == values.count - 1
                                  ? accent.opacity(0.8)
                                  : WidgetShared.text(scheme, scheme == .dark ? 0.18 : 0.28))
                            .frame(width: barWidth,
                                   height: max(2, CGFloat(value) / CGFloat(peak) * height))
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .frame(height: height, alignment: .bottom)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(WidgetShared.hairline(scheme))
                        .frame(height: 1)
                }
            } else {
                HStack(spacing: 6) {
                    Rectangle()
                        .fill(WidgetShared.hairline(scheme))
                        .frame(height: 1)
                    Text("还没有记录")
                        .font(.system(size: 9))
                        .foregroundStyle(WidgetShared.text(scheme, 0.3))
                        .lineLimit(1)
                }
                .frame(height: 18)
            }
        }
    }

    // MARK: - 最近录音

    private var recentRows: [(title: String, duration: Double?, date: Date?)] {
        entry.recentTitles.prefix(4).enumerated().map { index, title in
            (title,
             index < entry.recentDurations.count ? entry.recentDurations[index] : nil,
             index < entry.recentDates.count ? entry.recentDates[index] : nil)
        }
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(recentRows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title)
                            .font(.system(size: 10))
                            .foregroundStyle(WidgetShared.text(scheme, 0.72))
                            .lineLimit(1)
                        if let date = row.date {
                            Text(date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(WidgetShared.text(scheme, 0.3))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    if let duration = row.duration {
                        Text(durationText(duration))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(WidgetShared.text(scheme, 0.3))
                    }
                }
            }
        }
    }

    // MARK: - 底部动作

    private var actionRow: some View {
        Link(destination: URL(string: entry.isRecording ? WidgetShared.urlSchemeOpen : WidgetShared.urlSchemeRecord)!) {
            HStack(spacing: 5) {
                Image(systemName: entry.isRecording ? "arrow.up.right" : "record.circle")
                    .font(.system(size: 10, weight: .semibold))
                Text(entry.isRecording ? LocalizedStringKey("打开录音") : LocalizedStringKey("开始录音"))
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(entry.isRecording
                             ? WidgetShared.text(scheme, 0.55)
                             : (scheme == .dark ? accent : WidgetShared.text(scheme, 0.78)))
            .padding(.top, 8)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(WidgetShared.hairline(scheme))
                    .frame(height: 1)
            }
            .contentShape(Rectangle())
        }
    }

    // MARK: - 锁屏组件

    private var accessoryURL: URL {
        URL(string: entry.isRecording ? WidgetShared.urlSchemeOpen : WidgetShared.urlSchemeRecord)!
    }

    private var inlineAccessory: some View {
        Text(entry.isRecording
             ? LocalizedStringKey("录音中 · 打开")
             : LocalizedStringKey("\(entry.recordingCount) 条录音 · 今天 \(entry.todayMinutes) 分钟"))
            .widgetURL(accessoryURL)
    }

    private var circularAccessory: some View {
        ZStack {
            AccessoryWidgetBackground()
            if entry.isRecording, let start = entry.recordingStartedAt, !entry.isPaused {
                Text(timerInterval: start...Date.distantFuture,
                     pauseTime: nil,
                     countsDown: false,
                     showsHours: false)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .widgetAccentable()
            } else {
                VStack(spacing: 1) {
                    Image(systemName: entry.isRecording ? "pause.fill" : "waveform")
                        .font(.system(size: 12, weight: .semibold))
                        .widgetAccentable()
                    Text("\(entry.recordingCount)")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                }
            }
        }
        .widgetURL(accessoryURL)
    }

    private var rectangularAccessory: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isRecording ? "record.circle.fill" : "waveform")
                .font(.system(size: 16, weight: .semibold))
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.isRecording ? LocalizedStringKey("录音中") : LocalizedStringKey("AI录音"))
                    .font(.system(size: 11, weight: .semibold))
                Text(entry.isRecording
                     ? LocalizedStringKey("打开 App 查看")
                     : LocalizedStringKey("\(entry.recordingCount) 条 · 今天 \(entry.todayMinutes) 分钟"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .widgetURL(accessoryURL)
    }
}

struct RecordingWidget: Widget {
    let kind: String = "RecordingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecordingWidgetProvider()) { entry in
            RecordingWidgetView(entry: entry)
        }
        .configurationDisplayName("录音")
        .description("查看录音数量、今日时长并直接开始录音")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

@main
struct RecordingWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecordingWidget()
        RecordingLiveActivity()
    }
}
