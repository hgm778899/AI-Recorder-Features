import WidgetKit
import SwiftUI

/// 录音小组件：显示录音数量/最近一条，支持一键开始录音。
/// 数据通过 App Group UserDefaults 与主 App 共享；按钮通过 URL Scheme 唤起主 App。

enum WidgetShared {
    /// App Group 标识（与主 App、.entitlements 保持一致）
    static let suite = "group.com.nick.recordingapp"
    static let urlSchemeRecord = "recordingapp://record"
    static let urlSchemeOpen = "recordingapp://open"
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
                    .foregroundStyle(entry.isRecording ? Color.red : Color.pink)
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
                    .background((entry.isRecording ? Color.white.opacity(0.15) : Color.pink.opacity(0.85)), in: Capsule())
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
