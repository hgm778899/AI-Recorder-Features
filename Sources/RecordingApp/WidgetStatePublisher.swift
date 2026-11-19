import Foundation
import SwiftUI
import WidgetKit

/// 向小组件发布录音状态（写入 App Group UserDefaults，与小组件共享）。
enum WidgetStatePublisher {
    static let suite = "group.com.nick.recordingapp"

    @MainActor
    static func publish(store: RecordingStore, recorder: AudioRecorder) {
        guard let d = UserDefaults(suiteName: suite) else { return }
        let cal = Calendar.current

        d.set(recorder.isRecording, forKey: "isRecording")
        d.set(store.recordings.count, forKey: "recordingCount")
        d.set(store.recordings.first?.title ?? "", forKey: "recentTitle")
        d.set(store.recordings.prefix(4).map(\.title), forKey: "recentTitles")

        // 今日 / 近 7 天录音时长（分钟）
        let today = store.recordings.filter { cal.isDate($0.createdAt, inSameDayAs: Date()) }
        let week = store.recordings.filter {
            guard let days = cal.dateComponents([.day], from: $0.createdAt, to: Date()).day else { return false }
            return days <= 7
        }
        d.set(Int((today.reduce(0.0) { $0 + $1.duration } / 60).rounded()), forKey: "todayMinutes")
        d.set(Int((week.reduce(0.0) { $0 + $1.duration } / 60).rounded()), forKey: "weekMinutes")
        d.set(store.streak, forKey: "streakDays")
        d.synchronize()

        // 写入后立刻刷新小组件时间线；否则要等系统下次调度
        WidgetCenter.shared.reloadAllTimelines()
    }
}
