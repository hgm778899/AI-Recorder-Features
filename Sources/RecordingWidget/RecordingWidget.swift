import WidgetKit
import SwiftUI

/// 录音小组件：显示录音数量 / 今日时长 / 最近录音，支持一键开始录音。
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

    /// 卡片底色（跟随系统深浅色，un-slop：中性底 + 实心卡片）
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
    /// 今日录音时长（分钟）
    let todayMinutes: Int
    /// 最近 7 天录音时长（分钟）
    let weekMinutes: Int
    /// 连续录音天数
    let streakDays: Int
}

struct RecordingWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecordingWidgetEntry {
        RecordingWidgetEntry(date: Date(), recordingCount: 0, recentTitle: "", isRecording: false,
                             recentTitles: [], todayMinutes: 0, weekMinutes: 0, streakDays: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (RecordingWidgetEntry) -> Void) {
        completion(readState())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecordingWidgetEntry>) -> Void) {
        completion(Timeline(entries: [readState()], policy: .never))
    }

    private func readState() -> RecordingWidgetEntry {
        let d = UserDefaults(suiteName: WidgetShared.suite)
        return RecordingWidgetEntry(
            date: Date(),
            recordingCount: d?.integer(forKey: "recordingCount") ?? 0,
            recentTitle: d?.string(forKey: "recentTitle") ?? "",
            isRecording: d?.bool(forKey: "isRecording") ?? false,
            recentTitles: d?.stringArray(forKey: "recentTitles") ?? [],
            todayMinutes: d?.integer(forKey: "todayMinutes") ?? 0,
            weekMinutes: d?.integer(forKey: "weekMinutes") ?? 0,
            streakDays: d?.integer(forKey: "streakDays") ?? 0
        )
    }
}

struct RecordingWidgetView: View {
    var entry: RecordingWidgetProvider.Entry
    /// 尺寸族（测试时可注入，运行时由系统提供）
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var size: WidgetFamily { familyOverride ?? family }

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

    private var fullWidget: some View {
        VStack(alignment: .leading, spacing: size == .systemSmall ? 6 : 10) {
            header

            if family != .systemSmall {
                bigNumber
            }

            if size == .systemLarge {
                statsRow
            }

            if !recentLines.isEmpty {
                Divider().overlay(WidgetShared.hairline(scheme))
                recentList
            }

            Spacer(minLength: 0)

            actionButton
        }
        .padding(size == .systemSmall ? 12 : 14)
        .containerBackground(for: .widget) {
            WidgetShared.page(scheme)
        }
    }

    private var accessoryURL: URL {
        URL(string: entry.isRecording ? WidgetShared.urlSchemeOpen : WidgetShared.urlSchemeRecord)!
    }

    // MARK: - 锁屏小组件

    private var inlineAccessory: some View {
        Text(entry.isRecording
             ? LocalizedStringKey("录音中 · 打开")
             : LocalizedStringKey("\(entry.recordingCount) 条录音 · 今天 \(entry.todayMinutes) 分钟"))
            .widgetURL(accessoryURL)
    }

    private var circularAccessory: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: entry.isRecording ? "record.circle.fill" : "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                Text("\(entry.recordingCount)")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .widgetURL(accessoryURL)
    }

    private var rectangularAccessory: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isRecording ? "record.circle.fill" : "waveform")
                .font(.system(size: 17, weight: .semibold))
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.isRecording ? LocalizedStringKey("录音中") : LocalizedStringKey("AI录音"))
                    .font(.system(size: 12, weight: .semibold))
                Text("\(entry.recordingCount) 条 · 今天 \(entry.todayMinutes) 分钟")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .widgetURL(accessoryURL)
    }

    // MARK: - 头部
    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: entry.isRecording ? "record.circle.fill" : "waveform")
                .font(.system(size: size == .systemSmall ? 13 : 14, weight: .semibold))
                .foregroundStyle(entry.isRecording ? Color.red : accent)
            if family != .systemSmall {
                Text("AI录音")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WidgetShared.text(scheme, 0.85))
            }
            Spacer(minLength: 0)
            if entry.streakDays > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("\(entry.streakDays)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(WidgetShared.text(scheme, 0.5))
            }
        }
    }

    // MARK: - 大数字
    private var bigNumber: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(entry.recordingCount)")
                .font(.system(size: size == .systemLarge ? 34 : 26, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetShared.text(scheme))
            Text("条录音")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(WidgetShared.text(scheme, 0.5))
            Spacer(minLength: 0)
        }
    }

    // MARK: - 统计行（大尺寸）
    private var statsRow: some View {
        HStack(spacing: 10) {
            statCell("今天", "\(entry.todayMinutes)", "分钟")
            Rectangle().fill(WidgetShared.hairline(scheme)).frame(width: 0.5, height: 24)
            statCell("近 7 天", "\(entry.weekMinutes)", "分钟")
            Spacer(minLength: 0)
        }
    }

    private func statCell(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(LocalizedStringKey(label))
                .font(.system(size: 10))
                .foregroundStyle(WidgetShared.text(scheme, 0.45))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetShared.text(scheme))
                Text(unit)
                    .font(.system(size: 9))
                    .foregroundStyle(WidgetShared.text(scheme, 0.45))
            }
        }
    }

    // MARK: - 最近录音
    private var recentLines: [String] {
        var list = entry.recentTitles
        if list.isEmpty, !entry.recentTitle.isEmpty { list = [entry.recentTitle] }
        let maxCount = size == .systemLarge ? 4 : (size == .systemMedium ? 2 : 1)
        return Array(list.prefix(maxCount))
    }

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(recentLines, id: \.self) { title in
                HStack(spacing: 5) {
                    Circle()
                        .fill(accent.opacity(0.75))
                        .frame(width: 4, height: 4)
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(WidgetShared.text(scheme, 0.75))
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 按钮
    private var actionButton: some View {
        Link(destination: URL(string: entry.isRecording ? WidgetShared.urlSchemeOpen : WidgetShared.urlSchemeRecord)!) {
            HStack(spacing: 5) {
                Image(systemName: entry.isRecording ? "arrow.up.right.square" : "record.circle")
                    .font(.system(size: size == .systemSmall ? 12 : 11, weight: .semibold))
                Text(entry.isRecording ? LocalizedStringKey("打开录音") : LocalizedStringKey("开始录音"))
                    .font(.system(size: size == .systemSmall ? 12 : 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, size == .systemSmall ? 7 : 6)
            .background(entry.isRecording ? WidgetShared.text(scheme, 0.35) : accent,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct RecordingWidget: Widget {
    let kind: String = "RecordingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecordingWidgetProvider()) { entry in
            RecordingWidgetView(entry: entry)
        }
        .configurationDisplayName("录音")
        .description("查看录音数量并一键开始录音")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct RecordingWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecordingWidget()
        RecordingLiveActivity()
    }
}
