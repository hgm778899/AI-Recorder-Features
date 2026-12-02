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
        // 聚合逻辑单点维护在 StatsAggregation（与统计视图共享）
        StatsAggregation.weeklyDigest(recordings: store.recordings)
    }

    static let weeklyID = "weekly.digest"

    /// 关闭周报：取消已调度通知（此前关闭开关不会取消，推送会一直持续）
    static func cancelWeekly() async {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [weeklyID])
    }

    /// 当前是否已调度（供 UI 初始化时对齐真实状态）
    static func isWeeklyScheduled() async -> Bool {
        let reqs = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return reqs.contains { $0.identifier == weeklyID }
    }

    /// 启动时刷新已调度周报的内容。
    /// 通知内容是静态的（无法在投递时生成），只能在调度时算好；
    /// 因此每次启动重排一次（同 identifier 覆盖），保证内容最多滞后一次启动。
    static func refreshScheduledDigest(store: RecordingStore) async {
        // 仅在用户开启时重排（关闭状态不应凭空创建通知）
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        await scheduleWeekly(store: store)
    }

    static let enabledKey = "settings.weeklyDigest"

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
        // 同 identifier 覆盖旧请求：内容随每次调度刷新，且不会重复堆积
        let req = UNNotificationRequest(identifier: Self.weeklyID, content: content, trigger: trigger)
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
