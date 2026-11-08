import Foundation
import UserNotifications
import SwiftUI

/// 每日/每周录音报告推送。
@MainActor
enum DigestNotifier {

    static func requestAuth() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func buildBody(store: RecordingStore) -> String {
        let cal = Calendar.current
        let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let recent = store.recordings.filter { $0.createdAt >= weekAgo }
        let dur = recent.reduce(0.0) { $0 + $1.duration }
        let words = recent.reduce(0) { $0 + ($1.transcript?.count ?? 0) }
        var body = "本周录音 \(recent.count) 条 · \(formatDuration(dur)) · \(words) 字"
        if let top = store.allTags.first {
            body += " · 热门主题：\(top)"
        }
        return body
    }

    /// 每周一早 9 点推送周报
    static func scheduleWeekly(store: RecordingStore) async {
        guard await requestAuth() else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["weekly.digest"])
        let content = UNMutableNotificationContent()
        content.title = "AI录音 · 周报"
        content.body = buildBody(store: store)
        content.sound = .default
        var dc = DateComponents()
        dc.weekday = 2
        dc.hour = 9
        dc.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
        let req = UNNotificationRequest(identifier: "weekly.digest", content: content, trigger: trigger)
        try? await center.add(req)
    }

    static func sendTest(store: RecordingStore) async {
        guard await requestAuth() else { return }
        let content = UNMutableNotificationContent()
        content.title = "AI录音 · 报告"
        content.body = buildBody(store: store)
        content.sound = .default
        let req = UNNotificationRequest(identifier: "digest.test.\(UUID().uuidString)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
    }
}
