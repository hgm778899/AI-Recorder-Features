import Foundation

/// 语音结构化指令（免动手整理会议记录）
enum VoiceCommand: Equatable {
    /// 打一个标记（如「标记一下」「记一下」「重点」）
    case marker
    /// 追加一条要点（如「重点是 XXX」）
    case keyPoint(String)
    /// 追加一条待办（如「待办 XXX」「要做 XXX」）
    case actionItem(String)
    /// 追加一条结论（如「结论是 XXX」「决定 XXX」）
    case decision(String)

    /// 用于 UI 展示的简短描述
    var displayText: String {
        switch self {
        case .marker: return String(localized: "标记")
        case .keyPoint(let s): return String(localized: "要点：\(s)")
        case .actionItem(let s): return String(localized: "待办：\(s)")
        case .decision(let s): return String(localized: "结论：\(s)")
        }
    }
}

/// 语音指令解析（纯逻辑）：从识别文本的增量片段解析出结构化指令。
enum VoiceCommandParser {
    /// 录音控制命令："start" / "stop" / nil
    static func transportCommand(in text: String) -> String? {
        if text.contains("开始录音") { return "start" }
        if text.contains("停止录音") || text.hasSuffix("停止") { return "stop" }
        return nil
    }

    /// 解析结构化指令
    /// - 「标记一下」「打个标记」「记一下」→ .marker
    /// - 「重点是 XXX」「要点 XXX」→ .keyPoint(XXX)
    /// - 「待办 XXX」「要做 XXX」「记得 XXX」→ .actionItem(XXX)
    /// - 「结论是 XXX」「决定 XXX」「就这么定 XXX」→ .decision(XXX)
    static func parse(_ text: String) -> VoiceCommand? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }

        // 打标记（先判断，因为「标记」本身不含内容）
        let markerWords = ["标记一下", "做个标记", "打个标记", "做标记", "记一下", "标一下"]
        if markerWords.contains(where: { t.contains($0) }) {
            return .marker
        }

        // 重点：重点是 / 重点 / 要点是
        if let payload = extract(after: ["重点是", "要点是", "重点", "要点"], in: t) {
            return .keyPoint(payload)
        }
        // 待办：待办 / 要做 / 记得 / 需要做
        if let payload = extract(after: ["待办是", "待办", "要做的是", "要做", "记得要", "记得"], in: t) {
            return .actionItem(payload)
        }
        // 结论：结论是 / 决定 / 就这么定
        if let payload = extract(after: ["结论是", "结论", "决定是", "决定", "就这么定"], in: t) {
            return .decision(payload)
        }
        return nil
    }

    /// 抽取关键词之后的内容（去掉尾部语气词与标点）。
    /// 连接词不算内容且继续尝试下一个关键词；全部尝试完仍无内容返回 nil。
    static func extract(after keywords: [String], in text: String) -> String? {
        for kw in keywords {
            guard let range = text.range(of: kw) else { continue }
            var payload = String(text[range.upperBound...])
            payload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            payload = payload.trimmingCharacters(in: CharacterSet(charactersIn: "，。！？、,.!?;；:： "))
            // 去掉结尾的语气词
            for filler in ["吧", "啊", "呢", "哦", "了"] where payload.hasSuffix(filler) {
                payload = String(payload.dropLast())
                break
            }
            payload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            // 连接词（如「重点是」后的"是"）不算内容——
            // 注意必须终止整个查找：更短的关键词（"重点"）会在同一句里再次命中，
            // 把已剥离的"是"重新并进来，产出「是是」这类脏内容
            if ["是", "为", "就是", "叫"].contains(payload) { return nil }
            guard !payload.isEmpty, payload.count <= 200 else { return nil }
            return payload
        }
        return nil
    }
}
