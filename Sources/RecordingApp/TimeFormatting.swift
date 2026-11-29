import Foundation

/// 时长格式化（全局唯一实现）：
/// 不足 1 小时显 MM:SS，达到 1 小时自动升级为 H:MM:SS。
/// （长会议此前显示 60:00 / 90:00，与系统录音机习惯不符）
/// - Note: 截断语义——59.9 秒显示 00:59（进度条类展示用截断比四舍五入更符合直觉）。
func formatDuration(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}
