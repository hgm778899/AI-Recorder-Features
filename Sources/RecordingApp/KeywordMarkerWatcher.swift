import Foundation
import SwiftUI

/// 关键词自动打点：录音时实时匹配关键词，命中即在当前时刻打标记。
///
/// 典型场景：会议里说「重点」「决定」「风险」「待办」时自动留痕，
/// 事后按标记快速回听，不用手动拖进度条。
@MainActor
final class KeywordMarkerWatcher: ObservableObject {
    /// 命中的关键词（用于去重，避免同一词反复触发）
    @Published private(set) var hits: [KeywordHit] = []

    struct KeywordHit: Identifiable, Equatable {
        let id = UUID()
        let keyword: String
        let time: TimeInterval
    }

    /// 已扫描到的文本长度（final / partial 分开跟踪）
    private var lastScannedLength = 0
    private var lastFinalLen = 0
    private var lastPartialLen = 0
    private var lastFinalText = ""
    private var lastPartialText = ""
    private var recentHitTimes: [String: TimeInterval] = [:]
    /// 已打点过的「关键词@文本位置」，避免同一处文本重复打点
    private var seenPositions: Set<String> = []

    /// 关键词列表（空 = 不启用）
    private var keywords: [String] = []
    /// 命中后冷却时间（秒），同一关键词在此窗口内不重复打点
    private var cooldown: TimeInterval = 8

    init() {
        reload()
    }

    /// 从设置重新加载关键词与冷却时间
    func reload() {
        keywords = KeywordMarkerPrefs.keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        cooldown = KeywordMarkerPrefs.cooldown
    }

    var isEnabled: Bool { !keywords.isEmpty }

    /// 清空命中记录（新一轮录音）
    func reset() {
        hits.removeAll()
        lastScannedLength = 0
        lastFinalLen = 0
        lastPartialLen = 0
        lastFinalText = ""
        lastPartialText = ""
        recentHitTimes.removeAll()
        seenPositions.removeAll()
    }

    /// 检查新增文本，命中则回调打点
    /// - Parameters:
    ///   - finalText: 已确认的转写全文
    ///   - partialText: 尚未确认的部分（部分引擎会先出 partial）
    ///   - now: 当前录音时间（秒）
    ///   - onHit: 命中回调
    /// 求新增部分：取 new 相对 old 的最长公共前缀之后的子串
    static func appendedDelta(old: String, new: String) -> String {
        guard !new.isEmpty else { return "" }
        guard !old.isEmpty else { return new }
        let a = Array(old), b = Array(new)
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        guard i < b.count else { return "" }
        return String(b[i...])
    }

    func check(finalText: String, partialText: String, now: TimeInterval, onHit: (String) -> Void) {
        guard isEnabled else { return }

        // final / partial 分开跟踪新增部分：
        // 两者拼接后再比较长度不稳（partial 变短时总长会缩小，导致漏检）。
        //
        // 用「最长公共前缀」而不是「已处理长度」：
        // 识别结果被修正变短时，旧长度会永久挡住后续文本，关键词再也打不上点。
        let finalDelta = Self.appendedDelta(old: lastFinalText, new: finalText)
        let partialDelta = Self.appendedDelta(old: lastPartialText, new: partialText)
        lastFinalText = finalText
        lastPartialText = partialText
        lastFinalLen = finalText.count
        lastPartialLen = partialText.count

        let newParts = [finalDelta, partialDelta].filter { !$0.isEmpty }
        guard !newParts.isEmpty else { return }
        let scanText = newParts.joined(separator: " ")

        // 逐个关键词匹配（取最长的优先，避免「重要」被「要」抢先匹配）
        for keyword in keywords.sorted(by: { $0.count > $1.count }) {
            guard let range = scanText.range(of: keyword) else { continue }
            // 同一处文本只记一次：用「关键词 + 命中的文本指纹」去重
            let dedupeKey = "\(keyword)@\(scanText.count)-\(range.lowerBound.utf16Offset(in: scanText))"
            if seenPositions.contains(dedupeKey) { continue }
            // 冷却：同一关键词在该时间窗内不重复打点
            if let last = recentHitTimes[keyword], now - last < cooldown { continue }
            recentHitTimes[keyword] = now
            seenPositions.insert(dedupeKey)
            hits.append(KeywordHit(keyword: keyword, time: now))
            onHit(keyword)
            return  // 一次检查只打一个点，避免连爆
        }
    }

    /// 清理过期的冷却记录
    func pruneCooldowns(now: TimeInterval) {
        recentHitTimes = recentHitTimes.filter { now - $0.value < cooldown * 3 }
    }
}

/// 关键词打点的持久化设置
enum KeywordMarkerPrefs {
    private static let keywordsKey = "keywordMarker.keywords"
    private static let cooldownKey = "keywordMarker.cooldown"

    /// 默认关键词（首次使用时的推荐词）
    static let defaults = ["重点", "决定", "风险", "待办", "结论", "记住"]

    static var keywords: [String] {
        get {
            let raw = UserDefaults.standard.stringArray(forKey: keywordsKey)
            guard let raw else { return defaults }
            return raw
        }
        set {
            UserDefaults.standard.set(newValue, forKey: keywordsKey)
        }
    }

    /// 冷却时间（秒），默认 8 秒
    static var cooldown: TimeInterval {
        get {
            let v = UserDefaults.standard.double(forKey: cooldownKey)
            return v > 0 ? v : 8
        }
        set {
            UserDefaults.standard.set(max(1, newValue), forKey: cooldownKey)
        }
    }
}
