import Foundation
import SwiftUI

/// 纪要模板库：内置 + 用户自定义，支持 JSON 导入导出。
@MainActor
final class SummaryTemplateStore: ObservableObject {
    static let shared = SummaryTemplateStore()

    private static let templatesKey = "summary.customTemplates"
    private static let currentKey = "summary.template"

    /// 用户自定义模板
    @Published var customTemplates: [SummaryTemplate] {
        didSet { save() }
    }

    /// 当前选择的模板 id
    @Published var currentID: String {
        didSet { UserDefaults.standard.set(currentID, forKey: Self.currentKey) }
    }

    /// 内置模板
    static let builtIn: [SummaryTemplate] = [
        SummaryTemplate(id: "meeting", name: String(localized: "会议"), icon: "person.3.fill",
                       sections: [
                        SummarySection(kind: .summary, title: String(localized: "概要")),
                        SummarySection(kind: .keyPoints, title: String(localized: "讨论要点")),
                        SummarySection(kind: .decisions, title: String(localized: "会议决议")),
                        SummarySection(kind: .actions, title: String(localized: "待办事项"))
                       ],
                       prompt: """
                       你是专业会议纪要助手。分析录音转写文本，输出：
                       1. 一句话概要
                       2. 3-6 个要点（每条一行，以「·」开头）
                       3. 待办事项（以「☐」开头，没有则省略）
                       4. 决策/结论（以「✓」开头，没有则省略）
                       简洁精准。
                       """,
                       isBuiltIn: true),
        SummaryTemplate(id: "interview", name: String(localized: "访谈"), icon: "mic.fill",
                       sections: [
                        SummarySection(kind: .summary, title: String(localized: "访谈概要")),
                        SummarySection(kind: .keyPoints, title: String(localized: "对方观点")),
                        SummarySection(kind: .quotes, title: String(localized: "关键原话")),
                        SummarySection(kind: .actions, title: String(localized: "后续跟进"))
                       ],
                       prompt: """
                       你是专业访谈记录助手。分析这段访谈录音的转写文本，输出：
                       1. 一句话概要：受访者是谁、聊了什么
                       2. 3-6 个核心观点（每条一行，以「·」开头）
                       3. 关键原话（直接引用受访者有信息量的话，以「✓」开头，没有则省略）
                       4. 后续跟进事项（以「☐」开头，没有则省略）
                       注意区分提问者与受访者，只提炼受访者的观点，不要臆测未提及的信息。
                       """,
                       isBuiltIn: true),
        SummaryTemplate(id: "review", name: String(localized: "复盘"), icon: "arrow.triangle.2.circlepath",
                       sections: [
                        SummarySection(kind: .summary, title: String(localized: "复盘概要")),
                        SummarySection(kind: .keyPoints, title: String(localized: "做得好的")),
                        SummarySection(kind: .decisions, title: String(localized: "待改进项")),
                        SummarySection(kind: .actions, title: String(localized: "下一步行动"))
                       ],
                       prompt: """
                       你是项目复盘助手。分析这段复盘讨论的转写文本，输出：
                       1. 一句话概要：这次复盘的核心结论
                       2. 做得好的地方（每条一行，以「·」开头）
                       3. 待改进项（以「✓」开头，没有则省略）
                       4. 下一步行动（以「☐」开头，要有负责人和时间）
                       客观具体，不回避问题。
                       """,
                       isBuiltIn: true)
    ]

    private init() {
        let loaded: [SummaryTemplate]
        if let data = UserDefaults.standard.data(forKey: Self.templatesKey),
           let decoded = try? JSONDecoder().decode([SummaryTemplate].self, from: data) {
            loaded = decoded
        } else {
            loaded = []
        }
        customTemplates = loaded

        let saved = UserDefaults.standard.string(forKey: Self.currentKey) ?? "meeting"
        let known = Self.builtIn.map(\.id) + loaded.map(\.id)
        currentID = known.contains(saved) ? saved : "meeting"
    }

    private func save() {
        if let data = try? JSONEncoder().encode(customTemplates) {
            UserDefaults.standard.set(data, forKey: Self.templatesKey)
        }
    }

    /// 全部模板（内置 + 自定义）
    var allTemplates: [SummaryTemplate] { Self.builtIn + customTemplates }

    /// 当前模板
    var current: SummaryTemplate {
        allTemplates.first { $0.id == currentID } ?? Self.builtIn[0]
    }

    /// 模板分区标题（供 UI 取「要点/结论/待办」等标题）
    func title(for kind: SummarySection.Kind, fallback: String) -> String {
        current.sections.first { $0.kind == kind }?.title ?? fallback
    }

    /// 按 id 查模板
    func template(id: String) -> SummaryTemplate? {
        allTemplates.first { $0.id == id }
    }

    // MARK: - 自定义模板增删改

    /// 新建自定义模板（基于当前模板复制）
    @discardableResult
    func duplicateCurrent(as name: String) -> SummaryTemplate {
        let base = current
        let t = SummaryTemplate(name: name.isEmpty ? String(localized: "我的模板") : name,
                                icon: base.icon,
                                sections: base.sections,
                                prompt: base.prompt,
                                isBuiltIn: false)
        customTemplates.append(t)
        currentID = t.id
        return t
    }

    /// 更新自定义模板
    func update(_ template: SummaryTemplate) {
        guard let i = customTemplates.firstIndex(where: { $0.id == template.id }) else { return }
        customTemplates[i] = template
    }

    /// 删除自定义模板
    func remove(_ template: SummaryTemplate) {
        guard !template.isBuiltIn else { return }
        customTemplates.removeAll { $0.id == template.id }
        if currentID == template.id { currentID = "meeting" }
    }

    // MARK: - 导入导出

    /// 导出为 JSON 数据
    func exportData(_ templates: [SummaryTemplate]) -> Data? {
        try? JSONEncoder().encode(TemplateBundle(version: 1, exportedAt: Date(), templates: templates))
    }

    /// 解析导入的 JSON 数据
    func importData(_ data: Data) throws -> [SummaryTemplate] {
        let bundle = try JSONDecoder().decode(TemplateBundle.self, from: data)
        guard !bundle.templates.isEmpty else {
            throw TemplateImportError.empty
        }
        return bundle.templates.map { t in
            var copy = t
            // 导入的模板一律视为自定义，id 冲突则重新生成
            copy.isBuiltIn = false
            if allTemplates.contains(where: { $0.id == copy.id }) {
                copy.id = UUID().uuidString
            }
            if copy.sections.isEmpty {
                copy.sections = SummaryTemplateStore.builtIn[0].sections
            }
            if copy.prompt.isEmpty {
                copy.prompt = SummaryTemplateStore.builtIn[0].prompt
            }
            return copy
        }
    }

    /// 导入并合并到自定义模板
    @discardableResult
    func importTemplates(_ templates: [SummaryTemplate]) -> Int {
        let existing = Set(customTemplates.map(\.id))
        var added = 0
        for t in templates {
            var copy = t
            if existing.contains(copy.id) { copy.id = UUID().uuidString }
            customTemplates.append(copy)
            added += 1
        }
        return added
    }

    /// 导出文件（JSON）
    func writeExportFile(_ templates: [SummaryTemplate]) throws -> URL {
        guard let data = exportData(templates) else { throw TemplateImportError.encodeFailed }
        let name = templates.count == 1
            ? "纪要模板-\(templates[0].name).json"
            : "纪要模板-\(templates.count)个.json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 生成纪要（带模板）
    func generateSummary(transcript: String, duration: Double) async throws -> MeetingSummary {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIEngine.AIError.empty }

        // 优先云端大模型（已配置 Key）
        if LLMSettings.shared.isConfigured {
            let engine = AIEngine.shared
            engine.isGenerating = true
            defer { engine.isGenerating = false }
            do {
                let raw = try await LLMClient.chat(system: current.prompt,
                                                   user: String(text.prefix(6000)))
                return AIEngine.parseCloudSummary(raw, duration: duration)
            } catch {
                engine.statusText = String(localized: "云端模型出错：\(error.localizedDescription)，已降级")
            }
        }
        if #available(macOS 26.0, iOS 26.0, *), AIEngine.shared.isAvailable {
            let engine = AIEngine.shared
            engine.isGenerating = true
            defer { engine.isGenerating = false }
            do {
                return try await FoundationModelsBridge.generateSummary(text: text, duration: duration)
            } catch {
                engine.statusText = String(localized: "AI 模型出错，已用本地算法兜底")
            }
        }
        return SummaryEngine.summarize(text: text, duration: duration)
    }
}
