import Foundation
import EventKit

/// 日历关联：把录音时间和日历事件匹配，自动给出会议标题。
@MainActor
enum CalendarLink {

    /// 请求日历读取权限并返回与 date 最匹配的事件标题
    static func suggestTitle(for date: Date) async -> String? {
        let store = EKEventStore()
        let granted: Bool
        do {
            granted = try await store.requestFullAccessToEvents()
        } catch {
            return nil
        }
        guard granted else { return nil }

        let start = date.addingTimeInterval(-2 * 3600)
        let end = date.addingTimeInterval(2 * 3600)
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: pred)
        guard !events.isEmpty else { return nil }

        // 优先选时间上覆盖录音时刻的事件，否则选开始时间最接近的
        let overlapping = events.first { $0.startDate <= date && $0.endDate >= date }
        let best = overlapping ?? events.min {
            abs($0.startDate.timeIntervalSince(date)) < abs($1.startDate.timeIntervalSince(date))
        }
        return best?.title
    }
}
