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
