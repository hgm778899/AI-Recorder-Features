import Foundation
import SwiftUI

/// 跨录音知识库问答（RAG）：语义检索全部转写 + 大模型综合回答。
@MainActor
enum KnowledgeQA {

    static func answer(question: String, store: RecordingStore) async throws -> String {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            throw NSError(domain: "KnowledgeQA", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "请输入问题")])
        }
        let docs = store.recordings.compactMap { r -> (String, String)? in
            guard let t = r.transcript, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return (r.title, t)
        }
        guard !docs.isEmpty else {
            throw NSError(domain: "KnowledgeQA", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "还没有转写内容，先转写几条录音")])
        }

        let ranked = SemanticSearch.rank(query: q, candidates: docs.map { $0.1 })
        let top = ranked.prefix(3).map { docs[$0.index] }
        let context = top.map { "【\($0.0)】\n\($0.1.prefix(1500))" }.joined(separator: "\n\n")

        let instruction = """
        你是知识库问答助手。下面提供多条录音的转写片段。请综合这些资料回答问题，\
        注明信息来自哪条录音；资料中没有的不要编造。中文简洁回答。
        """
        if LLMSettings.shared.isConfigured {
            return try await LLMClient.chat(system: instruction, user: "资料：\n\(context)\n\n问题：\(q)")
        }
        if #available(macOS 26.0, iOS 26.0, *) {
            return try await FoundationModelsBridge.ask(question: q, context: context)
        }
        return "（未配置大模型）相关录音片段：\n" + context
    }
}
