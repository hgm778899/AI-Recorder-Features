import Foundation
import SwiftUI

/// 向小组件发布录音状态（写入 App Group UserDefaults，与小组件共享）。
enum WidgetStatePublisher {
    static let suite = "group.com.nick.recordingapp"

    @MainActor
    static func publish(store: RecordingStore, recorder: AudioRecorder) {
        guard let d = UserDefaults(suiteName: suite) else { return }
        d.set(recorder.isRecording, forKey: "isRecording")
        d.set(store.recordings.count, forKey: "recordingCount")
        d.set(store.recordings.first?.title ?? "", forKey: "recentTitle")
        d.synchronize()
    }
}
