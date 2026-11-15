import Foundation
import SwiftUI

/// 专业词库（热词）——提升方言 / 专有名词的识别准确率。
///
/// 一份词库同时喂给三条转写链路：
/// - 讯飞方言大模型：会话热词参数 `dhw`（utf-8，词之间用 `|` 分隔，单次 ≤1024 字符）
/// - Apple 本地识别：`contextualStrings`
/// - 自建服务器：multipart 字段 `hotwords`
///
/// 词库只存本机（UserDefaults），不会上传到任何服务器；
/// 只有调用识别接口时才随请求参数带出去。
final class HotwordStore: ObservableObject {
    static let shared = HotwordStore()

    /// 讯飞单次会话热词字符上限
    static let maxChars = 1024

    /// 用户维护的词（按添加顺序）
    @Published var words: [String] {
        didSet { save() }
    }

    private static let key = "asr.hotwords.list"
    /// 旧版本把热词存成一个逗号分隔字符串，迁移到新结构
    private static let legacyKey = "asr.hotwords"

    init() {
        var list = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        if list.isEmpty {
            let legacy = UserDefaults.standard.string(forKey: Self.legacyKey) ?? ""
            list = legacy
                .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" || $0 == "、" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        words = list
    }

    /// 用户词 + 当前专业领域词（去重）
    var allTerms: [String] {
        var out = words
        for t in DomainLexicon.terms(TranscriptionPrefs.domain) where !out.contains(t) {
            out.append(t)
        }
        return out
    }

    /// 已占用字符数（按最终 dhw 字符串算，最接近真实限制）
    var usedChars: Int { dhwValue?.count ?? 0 }

    var isFull: Bool { usedChars >= Self.maxChars }

    /// 拼成讯飞 `dhw` 参数值（nil = 不带热词）
    var dhwValue: String? {
        let list = allTerms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.replacingOccurrences(of: "|", with: "／") }
        guard !list.isEmpty else { return nil }
        let value = "utf-8;" + list.joined(separator: "|")
        guard value.count > Self.maxChars else { return value }
        return String(value.prefix(Self.maxChars))
    }

    @discardableResult
    func add(_ raw: String) -> Bool {
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !words.contains(word) else { return false }
        // 先按单条试算，超限直接拒绝
        let candidate = dhwValue.map { $0 + "|" + word } ?? "utf-8;" + word
        guard candidate.count <= Self.maxChars else { return false }
        words.append(word)
        return true
    }

    func remove(_ word: String) {
        words.removeAll { $0 == word }
    }

    func removeAll() {
        words.removeAll()
    }

    /// 批量导入（逗号 / 顿号 / 换行 / 空格分隔）
    @discardableResult
    func addBulk(_ text: String) -> Int {
        let parts = text
            .components(separatedBy: CharacterSet(charactersIn: "，,、;；\n\t "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var added = 0
        for p in parts where add(p) { added += 1 }
        return added
    }

    private func save() {
        UserDefaults.standard.set(words, forKey: Self.key)
    }
}
