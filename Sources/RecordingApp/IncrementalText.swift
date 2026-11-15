import Foundation

/// 增量文本：实时字幕只把「新出现的部分」交给下游，避免整段重复触发。
///
/// 用「最长公共前缀」做差集，而不是「已处理长度」：
/// - 识别结果被修正变短时，用长度判断会让旧长度永久挡住后续文本，关键词再也打不上点
/// - 完全重写 → 取全部新内容
/// - 没有新增 → 返回空串
enum IncrementalText {
    /// 求 new 相对 old 的新增部分
    static func appendedDelta(old: String, new: String) -> String {
        guard !new.isEmpty else { return "" }
        guard !old.isEmpty else { return new }
        let a = Array(old), b = Array(new)
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        guard i < b.count else { return "" }
        return String(b[i...])
    }
}
