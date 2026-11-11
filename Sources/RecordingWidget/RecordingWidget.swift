import WidgetKit
import SwiftUI

/// 录音小组件：显示录音数量/最近一条，支持一键开始录音。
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
}

struct RecordingWidgetEntry: TimelineEntry {
    let date: Date
    let recordingCount: Int
    let recentTitle: String
    let isRecording: Bool
}

struct RecordingWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecordingWidgetEntry {
        RecordingWidgetEntry(date: Date(), recordingCount: 0, recentTitle: "", isRecording: false)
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
            isRecording: d?.bool(forKey: "isRecording") ?? false
        )
    }
}

struct RecordingWidgetView: View {
    var entry: RecordingWidgetProvider.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: entry.isRecording ? "record.circle.fill" : "waveform.and.mic")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(entry.isRecording ? Color.red : WidgetShared.accent)
                Spacer()
                Text("\(entry.recordingCount) 条")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Text("录音")
                .font(.headline)
                .foregroundStyle(.white)
            if !entry.recentTitle.isEmpty {
                Text(entry.recentTitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Link(destination: URL(string: entry.isRecording ? WidgetShared.urlSchemeOpen : WidgetShared.urlSchemeRecord)!) {
                Label(entry.isRecording ? "打开录音" : "开始录音",
                      systemImage: entry.isRecording ? "arrow.up.right.square" : "record.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background((entry.isRecording ? Color.white.opacity(0.15) : WidgetShared.accent.opacity(0.85)), in: Capsule())
            }
        }
        .containerBackground(for: .widget) {
            Color(red: 0.07, green: 0.05, blue: 0.12)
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
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct RecordingWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecordingWidget()
        RecordingLiveActivity()
    }
}
