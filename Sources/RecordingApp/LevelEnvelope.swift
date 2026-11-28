import Foundation

/// 电平平滑包络：专用于「静音判定」这类需要抗噪声抖动的场景。
///
/// 瞬时 RMS 受麦克风底噪影响很大，噪声脉冲会瞬间超过静音阈值，
/// 把连续静音的计时反复清零，导致静音自动分段几乎不触发。
///
/// 这里用「上升快、下降慢」的非对称平滑：有声时迅速跟上（避免漏判有人说话），
/// 静音时缓慢回落（滤掉噪声脉冲）。UI 显示仍使用瞬时电平，不受此影响。
struct LevelEnvelope {
    /// 当前平滑后的电平
    private(set) var value: Float = 0
    /// 上升时间常数（秒）——越小越贴近瞬时值
    private let attack: Float
    /// 下降时间常数（秒）——越大越能过滤噪声抖动
    private let release: Float

    init(attack: Float = 0.15, release: Float = 0.30) {
        self.attack = max(0.0001, attack)
        self.release = max(0.0001, release)
    }

    /// 输入一个瞬时电平与经过时间（秒），返回新的平滑电平
    mutating func update(_ instant: Float, dt: Float) -> Float {
        // dt 钳制到 0.1 秒：单帧间隔再大也不应一次跳满（避免长间隔后瞬间失真）
        let step = max(0, min(dt, 0.1))
        let target = max(0, min(1, instant))
        let tau = target > value ? attack : release
        // 一阶低通：alpha = 1 - exp(-dt / tau)
        let alpha = 1 - exp(-step / tau)
        value += (target - value) * alpha
        if value < 1e-6 { value = 0 }
        return value
    }

    mutating func reset() {
        value = 0
    }
}
