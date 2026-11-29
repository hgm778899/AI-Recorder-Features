import Foundation

/// 录音时钟：统计「实际录制时长」，暂停期间不计时。
///
/// 之前直接用 `now - startTime` 计算时长，暂停 5 分钟再继续时：
/// - 显示时长会瞬间跳变 5 分钟
/// - 之后打的标记点时间与音频位置错位
/// - 自动停止 / 定时分段按墙钟触发，暂停也会被算进去
struct RecordingClock {
    /// 开始时间（墙钟秒）
    private(set) var startedAt: TimeInterval = 0
    /// 当前暂停开始的时刻；nil 表示未暂停
    private(set) var pausedAt: TimeInterval?
    /// 累计暂停时长
    private(set) var pausedTotal: TimeInterval = 0

    /// 开始新一段计时，清空所有暂停状态
    mutating func start(at now: TimeInterval) {
        startedAt = now
        pausedAt = nil
        pausedTotal = 0
    }

    /// 进入暂停；重复调用无副作用
    mutating func pause(at now: TimeInterval) {
        guard pausedAt == nil else { return }
        pausedAt = now
    }

    /// 结束暂停，返回本次暂停时长；未暂停时返回 0
    @discardableResult
    mutating func resume(at now: TimeInterval) -> TimeInterval {
        guard let began = pausedAt else { return 0 }
        let duration = max(0, now - began)
        pausedTotal += duration
        pausedAt = nil
        return duration
    }

    /// 截至 now 的实际录制时长（不含暂停）
    func elapsed(at now: TimeInterval) -> TimeInterval {
        let end = pausedAt ?? now
        return max(0, end - startedAt - pausedTotal)
    }

    var isPaused: Bool { pausedAt != nil }
}
