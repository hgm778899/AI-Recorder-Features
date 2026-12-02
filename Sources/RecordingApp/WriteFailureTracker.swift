import Foundation

/// 写盘失败报警状态机（纯逻辑，可测）。
///
/// 录音写盘失败此前是静默 catch：磁盘满时用户录完才发现缺内容。
/// 连续失败达到阈值才报警（单次抖动不打扰），且整个录音周期只报一次。
struct WriteFailureTracker {
    /// 连续失败多少次触发报警（约 60–120ms 音频）
    let threshold: Int
    private(set) var streak = 0
    private(set) var reported = false

    init(threshold: Int = 3) {
        self.threshold = max(1, threshold)
    }

    /// 记录一次失败；返回「本次是否应触发报警」
    mutating func recordFailure() -> Bool {
        streak += 1
        guard streak >= threshold, !reported else { return false }
        reported = true
        return true
    }

    /// 记录一次成功：清零连续计数（已报警过的保持已报警，不重复打扰）
    mutating func recordSuccess() {
        streak = 0
    }

    mutating func reset() {
        streak = 0
        reported = false
    }
}

/// 保存结果到 UI 反馈的映射（纯逻辑，可测）。
/// 各处保存流程都要「成功才提示成功」，此前是保存后无条件弹「已保存」。
enum SaveOutcome {
    /// 反馈动作
    enum Feedback: Equatable {
        case saved            // 提示成功 + 成功触感
        case failed(String)   // 提示错误（含可读原因），不弹成功

        /// 失败原因（成功时 nil）
        var errorText: String? {
            if case .failed(let reason) = self { return reason }
            return nil
        }
    }

    static func feedback(saved: Bool, errorMessage: String?) -> Feedback {
        guard saved else {
            let reason = (errorMessage?.isEmpty == false ? errorMessage! : "保存失败，请检查磁盘空间")
            return .failed(reason)
        }
        return .saved
    }

    /// 是否应计入「已分段」计数（保存失败时不该谎报）
    static func countsAsSegment(saved: Bool) -> Bool { saved }
}

/// 批量操作结果汇总（纯逻辑，可测）。
/// 此前批量删除/移动一律报「已完成」，部分失败时用户以为全部成功。
enum BatchOutcome {
    struct Summary: Equatable {
        let succeeded: Int
        let failed: Int
        let lastError: String?

        var total: Int { succeeded + failed }
        var allSucceeded: Bool { failed == 0 }
    }

    /// 逐条执行并按结果汇总（避免各处手写计数器）
    static func run<T>(_ items: [T], action: (T) -> Bool,
                       errorMessage: () -> String?) -> Summary {
        var ok = 0
        var lastError: String?
        for item in items {
            if action(item) { ok += 1 } else { lastError = errorMessage() ?? lastError }
        }
        return Summary(succeeded: ok, failed: items.count - ok, lastError: lastError)
    }

    /// 展示文案：全成功用 successText，部分失败带数量与原因
    static func text(_ s: Summary, successText: String, failurePrefix: String) -> String {
        guard !s.allSucceeded else { return successText }
        let reason = s.lastError ?? "未知错误"
        return "\(failurePrefix) \(s.succeeded) 条，\(s.failed) 条失败：\(reason)"
    }
}

/// 错误提示去重器（纯逻辑，可测）。
/// 元数据落盘失败会持续到下一次成功；逐条弹提示会刷屏，
/// 同一消息只提示一次，成功清除后再次失败可重新提示。
struct SaveErrorReporter {
    private(set) var lastReported: String?

    /// 有新错误则返回 true 并记录；否则返回 false
    mutating func shouldReport(_ message: String?) -> Bool {
        guard let message, message != lastReported else { return false }
        lastReported = message
        return true
    }

    /// 保存成功：清掉去重记录，允许同问题再出现时重新提示
    mutating func clear() { lastReported = nil }
}
