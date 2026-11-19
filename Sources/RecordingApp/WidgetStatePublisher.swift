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
        d.set(recorder.isPaused, forKey: "isPaused")
        d.set(recorder.durationSeconds, forKey: "currentDuration")
        d.set(store.recordings.count, forKey: "recordingCount")
        d.set(store.recordings.first?.title ?? "", forKey: "recentTitle")
        d.set(store.recordings.prefix(4).map(\.title), forKey: "recentTitles")
        d.set(store.recordings.prefix(4).map(\.duration), forKey: "recentDurations")
        d.set(store.recordings.prefix(4).map(\.createdAt), forKey: "recentDates")
        d.set(store.recordings.reduce(Int64(0)) { $0 + $1.byteSize }, forKey: "totalBytes")

        // 录音中的起点：小组件用 Text(timerInterval:) 自己走秒
        if recorder.isRecording {
            d.set(Date().addingTimeInterval(-recorder.durationSeconds), forKey: "recordingStartedAt")
        } else {
            d.removeObject(forKey: "recordingStartedAt")
        }

        // 今日 / 近 7 天录音时长（分钟）
        let today = store.recordings.filter { cal.isDate($0.createdAt, inSameDayAs: Date()) }
        let week = store.recordings.filter {
            guard let days = cal.dateComponents([.day], from: $0.createdAt, to: Date()).day else { return false }
            return days <= 7
        }
        d.set(Int((today.reduce(0.0) { $0 + $1.duration } / 60).rounded()), forKey: "todayMinutes")
        d.set(Int((week.reduce(0.0) { $0 + $1.duration } / 60).rounded()), forKey: "weekMinutes")
        d.set(week.count, forKey: "weekCount")
        d.set(store.streak, forKey: "streakDays")

        // 最近 7 天每日时长（分钟）与条数：条数用于组件趋势，短录音不会缩成 0
        var last7Minutes: [Int] = []
        var last7Counts: [Int] = []
        for offset in (0..<7).reversed() {
            guard let day = cal.date(byAdding: .day, value: -offset, to: Date()) else {
                last7Minutes.append(0)
                last7Counts.append(0)
                continue
            }
            let items = store.recordings.filter { cal.isDate($0.createdAt, inSameDayAs: day) }
            let total = items.reduce(0.0) { $0 + $1.duration }
            last7Minutes.append(Int((total / 60).rounded()))
            last7Counts.append(items.count)
        }
        d.set(last7Minutes, forKey: "last7Days")
        d.set(last7Counts, forKey: "last7DaysCounts")

        d.synchronize()

        // 写入后立刻刷新小组件时间线；否则要等系统下次调度
        WidgetCenter.shared.reloadAllTimelines()
    }
}
