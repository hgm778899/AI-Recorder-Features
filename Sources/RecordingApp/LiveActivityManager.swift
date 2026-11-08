#if os(iOS)
import Foundation
import ActivityKit
import SwiftUI
import RecordingShared

/// 管理 Live Activity 的开始 / 更新 / 结束。
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var activity: Activity<RecordingActivityAttributes>?

    func start(title: String) {
        #if os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attr = RecordingActivityAttributes(title: title)
        let state = RecordingActivityAttributes.ContentState(duration: 0, isPaused: false)
        activity = try? Activity.request(attributes: attr,
                                         content: ActivityContent(state: state, staleDate: nil))
        #endif
    }

    func update(duration: Double, isPaused: Bool) {
        #if os(iOS)
        guard let activity else { return }
        let state = RecordingActivityAttributes.ContentState(duration: duration, isPaused: isPaused)
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
        #endif
    }

    func end() {
        #if os(iOS)
        guard let activity else { return }
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
        self.activity = nil
        #endif
    }
}
#endif
