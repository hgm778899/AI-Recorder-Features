import Foundation

/// 自动停止 / 自动分段的判定状态机（纯逻辑，便于测试）。
///
/// 之前这段逻辑写在 `tick()` 里，且位于「窗口不可见时提前 return」之后，
/// 导致 App 最小化 / 切到后台时自动停止与静音分段全部失效。
struct AutoStopPolicy {
    enum Action: Equatable {
        case none
        case stop
        case segment
    }

    var autoStopAfter: TimeInterval?
    var segmentEvery: TimeInterval?
    var segmentBySilence: Bool
    var silenceDuration: TimeInterval
    /// 显示电平低于此值视为静音（约 -41 dBFS）
    var silenceThreshold: Float = 0.30

    private(set) var currentSegmentStart: TimeInterval = 0
    private(set) var silenceStartTime: TimeInterval?
    /// 已触发过动作，等待上层停止 / 重启
    private(set) var triggered = false

    init(autoStopAfter: TimeInterval? = nil,
         segmentEvery: TimeInterval? = nil,
         segmentBySilence: Bool = false,
         silenceDuration: TimeInterval = 2.0) {
        self.autoStopAfter = autoStopAfter
        self.segmentEvery = segmentEvery
        self.segmentBySilence = segmentBySilence
        self.silenceDuration = silenceDuration
    }

    mutating func reset() {
        currentSegmentStart = 0
        silenceStartTime = nil
        triggered = false
    }

    /// 距离下一次定时分段的剩余时间（未启用定时分段时为 0）
    func nextSegmentRemaining(elapsed: TimeInterval) -> TimeInterval {
        guard let segmentEvery else { return 0 }
        return max(0, segmentEvery - (elapsed - currentSegmentStart))
    }

    /// 每帧调用：返回本帧应执行的动作
    mutating func evaluate(elapsed: TimeInterval, smoothLevel: Float) -> Action {
        guard !triggered else { return .none }

        // 自动停止优先
        if let autoStopAfter, elapsed >= autoStopAfter {
            triggered = true
            return .stop
        }

        // 定时分段
        if let segmentEvery, elapsed - currentSegmentStart >= segmentEvery {
            triggered = true
            return .segment
        }

        // 静音分段
        if segmentBySilence {
            if smoothLevel < silenceThreshold {
                if let start = silenceStartTime {
                    if elapsed - start >= silenceDuration {
                        triggered = true
                        return .segment
                    }
                } else {
                    silenceStartTime = elapsed
                }
            } else {
                silenceStartTime = nil
            }
        }

        return .none
    }
}
