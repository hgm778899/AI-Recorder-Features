import Foundation

/// 纪要模板：可序列化，支持导入导出与自定义。
///
/// 内置模板（会议 / 访谈 / 复盘）是同一套数据结构的预置实例，
/// 用户可以基于它们另存为自定义模板，也可以从 JSON 文件导入。
struct SummaryTemplate: Codable, Equatable, Identifiable, Hashable {
    /// 唯一 id（导入时若缺失则自动生成）
    var id: String
    /// 模板名
    var name: String
    /// 图标名（SF Symbol）
    var icon: String
    /// 分区列表
    var sections: [SummarySection]
    /// 云端模型提示词
    var prompt: String
    /// 是否为内置模板（内置模板不可删除）
    var isBuiltIn: Bool = false

    init(id: String = UUID().uuidString,
         name: String,
         icon: String,
         sections: [SummarySection],
         prompt: String,
         isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.icon = icon
        self.sections = sections
        self.prompt = prompt
        self.isBuiltIn = isBuiltIn
    }
}

/// 纪要分区
struct SummarySection: Codable, Equatable, Identifiable, Hashable {
    /// 分区类型
    var kind: Kind
    /// 分区标题
    var title: String
    /// 稳定唯一标识（解码旧数据缺失时为空，回退到 kind-title），保证 ForEach 中 id 唯一
    var uid: String = ""

    enum Kind: String, Codable, Equatable, Hashable, CaseIterable {
        case summary, keyPoints, decisions, actions, quotes

        var icon: String {
            switch self {
            case .summary: return "text.alignleft"
            case .keyPoints: return "list.bullet"
            case .decisions: return "checkmark.seal"
            case .actions: return "checklist"
            case .quotes: return "quote.opening"
            }
        }

        /// 本地兜底摘要里对应的字段
        var fieldName: String {
            switch self {
            case .summary: return "概要"
            case .keyPoints: return "要点"
            case .decisions: return "结论"
            case .actions: return "待办"
            case .quotes: return "关键原话"
            }
        }
    }

    var id: String { !uid.isEmpty ? uid : "\(kind.rawValue)-\(title)" }

    init(kind: Kind, title: String) {
        self.kind = kind
        self.title = title
        self.uid = UUID().uuidString
    }

    enum CodingKeys: String, CodingKey {
        case kind, title, uid
    }

    /// 自定义解码：旧数据无 uid 键时保持为空，回退到 kind-title 作 id，避免导入/云同步旧模板解码失败
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        uid = try c.decodeIfPresent(String.self, forKey: .uid) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(uid, forKey: .uid)
    }
}

/// 导入/导出用的 JSON 包
struct TemplateBundle: Codable {
    var version: Int
    var exportedAt: Date
    var templates: [SummaryTemplate]
}

enum TemplateImportError: LocalizedError {
    case empty
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .empty: return "文件中没有模板"
        case .encodeFailed: return "导出失败"
        }
    }
}
