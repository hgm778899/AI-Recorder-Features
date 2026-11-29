import Foundation

/// 一阶高通滤波器：去除直流偏移与极低频电流声。
///
/// 每个声道维护独立的滤波状态。之前用一对标量 `prevIn/prevOut` 供所有声道共用，
/// 立体声时第 2 声道会接着第 1 声道的状态继续算，产生串扰；
/// 且状态在两次录音之间不复位，新录音开头会带上一段的残留瞬态。
struct HighpassFilter {
    /// 截止频率（Hz）
    let cutoff: Float
    /// 平滑系数，由采样率与截止频率决定
    private(set) var alpha: Float = 0
    private var sampleRate: Float = 0
    private var prevIn: [Float] = []
    private var prevOut: [Float] = []

    init(cutoff: Float = 60) {
        self.cutoff = max(1, cutoff)
    }

    /// 按声道数与采样率配置；参数变化时自动复位，重复调用无副作用
    mutating func configure(channels: Int, sampleRate: Float) {
        let ch = max(1, channels)
        let fs = sampleRate > 0 ? sampleRate : 48000
        if prevIn.count != ch || self.sampleRate != fs {
            prevIn = Array(repeating: 0, count: ch)
            prevOut = Array(repeating: 0, count: ch)
            self.sampleRate = fs
            let rc: Float = 1.0 / (2.0 * .pi * cutoff)
            let dt: Float = 1.0 / fs
            alpha = rc / (rc + dt)
        }
    }

    /// 清空滤波状态（保留系数），用于开始新录音
    mutating func reset() {
        for i in prevIn.indices {
            prevIn[i] = 0
            prevOut[i] = 0
        }
    }

    /// 处理单个采样；返回限幅到 [-1, 1] 的输出
    mutating func step(_ x: Float, channel: Int) -> Float {
        guard !prevIn.isEmpty else { return x }
        let ch = min(max(0, channel), prevIn.count - 1)
        let y = alpha * (prevOut[ch] + x - prevIn[ch])
        prevIn[ch] = x
        prevOut[ch] = y
        return min(1, max(-1, y))
    }
}
