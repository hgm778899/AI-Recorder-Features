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
