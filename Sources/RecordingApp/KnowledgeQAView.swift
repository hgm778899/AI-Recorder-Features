import SwiftUI

/// 跨录音知识库问答（RAG）界面：语义检索全部转写 + 大模型综合回答 + 引用来源 + 多轮追问。
struct KnowledgeQAView: View {
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var conversation = KnowledgeQA.Conversation()
    @State private var busy = false
    /// 跳转到某条证据
    @State private var jumpTarget: KnowledgeQA.Evidence?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("问所有录音", systemImage: "books.vertical.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text())
                Spacer()
                if !conversation.isEmpty {
                    Button {
                        conversation = KnowledgeQA.Conversation()
                    } label: {
                        Label(String(localized: "新对话"), systemImage: "arrow.counterclockwise")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.5))
                    }
                    .buttonStyle(.plain)
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.text(0.4))
                }
                .buttonStyle(.plain)
            }

            // 对话历史
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if conversation.isEmpty {
                            Text(String(localized: "语义检索全部录音的转写片段，再由大模型综合回答。答案下方会列出引用来源，点按可跳到对应录音。可以连续追问。"))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text(0.35))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        ForEach(conversation.turns) { turn in
                            turnView(turn)
                                .id(turn.id)
                        }

                        if busy {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(String(localized: "检索中…"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.text(0.45))
                            }
                        }
                    }
                }
                .onChange(of: conversation.turns.count) { _, _ in
                    if let last = conversation.turns.last {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            // 问题输入
            HStack(spacing: 8) {
                TextField(String(localized: "如：所有会议里关于方言的结论是什么？"), text: $question)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.text())
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Theme.surface(0.06), in: Capsule())
                    .onSubmit { ask() }
                Button { ask() } label: {
                    Image(systemName: busy ? "hourglass" : "arrow.up.circle.fill")
                        .font(.system(size: 24)).foregroundStyle(Theme.shadeDeep)
                }
                .buttonStyle(.plain)
                .disabled(busy || question.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 440, height: 500)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .background(AppCanvasBackground())
        .sheet(item: $jumpTarget) { e in
            if let rec = store.recordings.first(where: { $0.id == e.recordingID }) {
                // 高亮：主句 + 同一证据里的其它句子（多句连续高亮）
                let phrases = e.sentences.map(\.text)
                PlayerView(recording: rec,
                           initialSeekTime: e.time,
                           highlightText: phrases.first ?? e.text,
                           extraHighlightTexts: Array(phrases.dropFirst()))
                    .environmentObject(store)
                    #if os(iOS)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    #endif
            }
        }
    }

    /// 一轮问答
    private func turnView(_ turn: KnowledgeQA.Turn) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // 提问
            HStack(spacing: 5) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.45))
                Text(turn.question)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text(0.8))
            }

            // 回答
            Text(turn.answer)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.88))
                .textSelection(.enabled)
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, alignment: .leading)

            // 引用来源
            if !turn.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(String(localized: "引用来源"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.text(0.45))
                        Spacer()
                        if !turn.usedModel {
                            Text(String(localized: "本地检索（未配置大模型）"))
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.text(0.35))
                        }
                    }
                    ForEach(turn.evidence) { e in
                        Button {
                            jumpTarget = e
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: "quote.bubble")
                                        .font(.system(size: 9))
                                        .foregroundStyle(Theme.shared.accent)
                                    Text(e.recordingTitle)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Theme.text(0.75))
                                    Text(formatDuration(e.time))
                                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Theme.shared.accent)
                                    if e.score > 0 {
                                        Text(String(format: "%.0f%%", e.score * 100))
                                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(Theme.text(0.35))
                                    }
                                }
                                // 句子级引用：只显示最相关的句子
                                if e.sentences.isEmpty {
                                    Text(e.text)
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.text(0.6))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                } else {
                                    ForEach(e.sentences.prefix(2)) { s in
                                        Button {
                                            // 跳到该句的精确时间点
                                            jumpTarget = KnowledgeQA.Evidence(recordingID: e.recordingID,
                                                                 recordingTitle: e.recordingTitle,
                                                                 recordingCreatedAt: e.recordingCreatedAt,
                                                                 time: s.time,
                                                                 text: s.text,
                                                                 score: s.score)
                                        } label: {
                                            HStack(alignment: .top, spacing: 4) {
                                                Text("▸")
                                                    .font(.system(size: 8))
                                                    .foregroundStyle(Theme.shared.accent.opacity(0.7))
                                                Text(s.text)
                                                    .font(.system(size: 10, weight: s.score > 0.5 ? .medium : .regular))
                                                    .foregroundStyle(s.score > 0.5 ? Theme.text(0.85) : Theme.text(0.55))
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                Spacer(minLength: 4)
                                                // 句子级时间戳
                                                Text(formatDuration(s.time))
                                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(Theme.shared.accent.opacity(0.8))
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 16)
            }
        }
        .padding(.bottom, 4)
    }

    private func ask() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        question = ""
        busy = true
        let current = conversation
        Task {
            defer { busy = false }
            do {
                let answer = try await KnowledgeQA.answer(question: q, store: store, conversation: current)
                conversation = KnowledgeQA.append(question: q, answer: answer, to: current)
            } catch {
                conversation = KnowledgeQA.append(
                    question: q,
                    answer: KnowledgeQA.Answer(text: String(localized: "出错：\(error.localizedDescription)")),
                    to: current)
            }
        }
    }
}
