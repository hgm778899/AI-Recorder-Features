#if os(iOS)
import WidgetKit
import SwiftUI
import ActivityKit
import RecordingShared

/// 灵动岛 / 锁屏 Live Activity UI。
/// 注意：RecordingActivityAttributes 必须与主 App 处于同一共享模块（见 INTEGRATIONS_SETUP.md），
/// 否则 ActivityKit 无法把主 App 创建的活动匹配到本扩展的 UI。
struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            // 锁屏 / 横幅
            HStack(spacing: 12) {
                Image(systemName: context.state.isPaused ? "pause.circle.fill" : "mic.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.title).font(.headline)
                    Text(Self.fmt(context.state.duration))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.6))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "mic.fill").foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(Self.fmt(context.state.duration))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.isPaused ? LocalizedStringKey("已暂停") : LocalizedStringKey("录音中"))
                        .font(.caption)
                }
            } compactLeading: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            } compactTrailing: {
                Text(Self.fmt(context.state.duration))
                    .font(.caption2).monospacedDigit()
            } minimal: {
                Image(systemName: "mic.fill").foregroundStyle(.red)
            }
        }
    }

    static func fmt(_ s: Double) -> String {
        let m = Int(s) / 60, sec = Int(s) % 60
        return String(format: "%02d:%02d", m, sec)
    }
}
#endif
