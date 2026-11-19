import Foundation
import EventKit

/// 把口述待办写入系统「提醒事项 / 日历」（macOS 14+，需用户授权）
enum ReminderIntegration {

    enum IntegrationError: LocalizedError {
        case denied(String)
        var errorDescription: String? {
            switch self {
            case .denied(let name): return String(localized: "未获得「\(name)」访问权限，请在系统设置中允许。")
            }
        }
    }

    /// 根据文本猜一个提醒时间（简单启发式）
    static func suggestDueDate(for text: String) -> Date {
        let cal = Calendar.current
        let now = Date()
        let lower = text.lowercased()

        if lower.contains("明天") {
            let d = cal.date(byAdding: .day, value: 1, to: now) ?? now
            return cal.date(bySettingHour: 9, minute: 0, second: 0, of: d) ?? d
        }
        if lower.contains("下周") {
            let d = cal.date(byAdding: .day, value: 7, to: now) ?? now
            return cal.date(bySettingHour: 9, minute: 0, second: 0, of: d) ?? d
        }
        if lower.contains("今天") {
            return cal.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        }
        let d = cal.date(byAdding: .day, value: 1, to: now) ?? now
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: d) ?? d
    }

    static func addToReminders(title: String, due: Date) async throws {
        let store = EKEventStore()
        let granted = try await requestRemindersAccess(store)
        guard granted else { throw IntegrationError.denied("提醒事项") }

        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = store.defaultCalendarForNewReminders()
        var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        comps.timeZone = .current
        reminder.dueDateComponents = comps
        try store.save(reminder, commit: true)
    }

    /// 批量写入提醒事项（一次事务提交），返回成功条数
    @discardableResult
    static func addAllToReminders(_ items: [(title: String, due: Date)]) async throws -> Int {
        guard !items.isEmpty else { return 0 }
        let store = EKEventStore()
        let granted = try await requestRemindersAccess(store)
        guard granted else { throw IntegrationError.denied("提醒事项") }

        let cal = store.defaultCalendarForNewReminders()
        var count = 0
        for item in items {
            let reminder = EKReminder(eventStore: store)
            reminder.title = item.title
            reminder.calendar = cal
            var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.due)
            comps.timeZone = .current
            reminder.dueDateComponents = comps
            try store.save(reminder, commit: false)
            count += 1
        }
        try store.commit()
        return count
    }

    /// 批量写入日历事件
    @discardableResult
    static func addAllToCalendar(_ items: [(title: String, start: Date)]) async throws -> Int {
        guard !items.isEmpty else { return 0 }
        let store = EKEventStore()
        let granted = try await requestEventsAccess(store)
        guard granted else { throw IntegrationError.denied("日历") }

        let cal = store.defaultCalendarForNewEvents
        var count = 0
        for item in items {
            let event = EKEvent(eventStore: store)
            event.title = item.title
            event.startDate = item.start
            event.endDate = item.start.addingTimeInterval(3600)
            event.calendar = cal
            try store.save(event, span: .thisEvent, commit: false)
            count += 1
        }
        try store.commit()
        return count
    }

    static func addToCalendar(title: String, start: Date) async throws {
        let store = EKEventStore()
        let granted = try await requestEventsAccess(store)
        guard granted else { throw IntegrationError.denied("日历") }

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(3600)
        event.calendar = store.defaultCalendarForNewEvents
        try store.save(event, span: .thisEvent, commit: true)
    }

    // MARK: - 权限
    private static func requestRemindersAccess(_ store: EKEventStore) async throws -> Bool {
        if #available(macOS 14.0, *) {
            return try await withCheckedThrowingContinuation { cont in
                store.requestFullAccessToReminders { granted, error in
                    if let error { cont.resume(throwing: error) }
                    else { cont.resume(returning: granted) }
                }
            }
        } else {
            return try await withCheckedThrowingContinuation { cont in
                store.requestAccess(to: .reminder) { granted, error in
                    if let error { cont.resume(throwing: error) }
                    else { cont.resume(returning: granted) }
                }
            }
        }
    }

    private static func requestEventsAccess(_ store: EKEventStore) async throws -> Bool {
        if #available(macOS 14.0, *) {
            return try await withCheckedThrowingContinuation { cont in
                store.requestFullAccessToEvents { granted, error in
                    if let error { cont.resume(throwing: error) }
                    else { cont.resume(returning: granted) }
                }
            }
        } else {
            return try await withCheckedThrowingContinuation { cont in
                store.requestAccess(to: .event) { granted, error in
                    if let error { cont.resume(throwing: error) }
                    else { cont.resume(returning: granted) }
                }
            }
        }
    }
}
