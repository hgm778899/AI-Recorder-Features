import Foundation

/// 录音库文件夹（手动归档）。
/// 文件夹只存在于 meta 层（文件夹 id 存在每条录音上），不移动磁盘文件，
/// 删除文件夹时录音回到「未归档」，不会丢数据。
struct LibraryFolder: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    /// 创建时间（排序用）
    var createdAt: Date = Date()
    /// 展示图标（SF Symbol 名），创建时可选
    var icon: String = "folder"

    init(name: String, icon: String = "folder") {
        self.id = UUID()
        self.name = name
        self.icon = icon
    }
}

/// 智能收藏夹的匹配规则：一条录音满足全部条件才算命中。
struct SmartFolderRule: Codable, Equatable {
    /// 是否要求包含待办（actionItems 非空，由转写摘要判定）
    var requireActionItems: Bool = false
    /// 是否要求已转写
    var requireTranscript: Bool = true
    /// 是否要求已加星标（置顶）
    var requirePinned: Bool = false
    /// 要求含全部标签（空 = 不限）
    var requireTags: [String] = []
    /// 录制时间范围（天）：nil = 不限；7 = 最近 7 天
    var withinDays: Int? = nil
    /// 最短时长（秒）：nil = 不限
    var minDuration: Double? = nil
    /// 标题包含（大小写不敏感）：空 = 不限
    var titleContains: String = ""

    var isEmpty: Bool {
        !requireActionItems && requireTranscript == false && !requirePinned
            && requireTags.isEmpty && withinDays == nil && minDuration == nil
            && titleContains.isEmpty
    }
}

/// 智能收藏夹：命名规则 + 匹配条件。规则变化时列表实时更新，无需手动整理。
struct SmartFolder: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var icon: String = "sparkles"
    var rule: SmartFolderRule
    var createdAt: Date = Date()

    init(name: String, icon: String = "sparkles", rule: SmartFolderRule) {
        self.id = UUID()
        self.name = name
        self.icon = icon
        self.rule = rule
    }
}

/// 组织排序（纯逻辑，可测）：文件夹/智能收藏夹的数组重排语义
enum LibraryOrder {
    /// 把 from 位置的元素移到 to 位置（remove + insert 语义）
    /// - Returns: 重排后的新数组；越界时返回 nil（调用方保持原序）
    static func reordered<T>(_ items: [T], from: Int, to: Int) -> [T]? {
        guard items.indices.contains(from), to >= 0, to < items.count, from != to else { return nil }
        var copy = items
        let item = copy.remove(at: from)
        copy.insert(item, at: to)
        return copy
    }
}

/// 规则匹配引擎（纯逻辑，可测）。
enum SmartFolderEngine {
    /// 判断单条录音是否命中规则
    static func matches(_ rule: SmartFolderRule,
                        recording: RecordingStore.Recording,
                        now: Date = Date()) -> Bool {
        // 已转写
        if rule.requireTranscript {
            let t = recording.transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if t.isEmpty { return false }
        }
        // 含待办（用摘要引擎的待办检测）
        if rule.requireActionItems {
            let transcript = recording.transcript ?? ""
            guard !transcript.isEmpty else { return false }
            let summary = SummaryEngine.summarize(text: transcript, duration: recording.duration)
            if summary.actionItems.isEmpty { return false }
        }
        // 星标
        if rule.requirePinned, !recording.pinned { return false }
        // 标签：要求全部包含
        for tag in rule.requireTags where !recording.tags.contains(tag) { return false }
        // 时间范围
        if let days = rule.withinDays {
            guard let created = recording.createdAt as Date? else { return false }
            let cutoff = now.addingTimeInterval(-Double(days) * 86400)
            if created < cutoff { return false }
        }
        // 最短时长
        if let minDur = rule.minDuration, recording.duration < minDur { return false }
        // 标题包含（大小写不敏感）
        let needle = rule.titleContains.trimmingCharacters(in: .whitespaces).lowercased()
        if !needle.isEmpty, !recording.title.lowercased().contains(needle) { return false }
        return true
    }

    /// 过滤整个录音库
    static func filter(recordings: [RecordingStore.Recording],
                       by rule: SmartFolderRule,
                       now: Date = Date()) -> [RecordingStore.Recording] {
        recordings.filter { matches(rule, recording: $0, now: now) }
    }
}
