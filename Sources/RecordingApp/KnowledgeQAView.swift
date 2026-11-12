import SwiftUI

/// 跨录音知识库问答（RAG）界面：语义检索全部转写 + 大模型综合回答 + 引用来源。
struct KnowledgeQAView: View {
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var result: KnowledgeQA.Answer?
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
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.text(0.4))
                }
                .buttonStyle(.plain)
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

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let r = result {
                        // 回答
                        Text(r.text)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.88))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        // 引用来源
                        if !r.evidence.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(String(localized: "引用来源"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.text(0.45))
                                    Spacer()
                                    if !r.usedModel {
                                        Text(String(localized: "本地检索（未配置大模型）"))
                                            .font(.system(size: 9))
                                            .foregroundStyle(Theme.text(0.35))
                                    }
                                }
                                ForEach(r.evidence) { e in
                                    Button {
                                        jumpTarget = e
                                    } label: {
                                        HStack(alignment: .top, spacing: 6) {
                                            Image(systemName: "quote.bubble")
                                                .font(.system(size: 9))
                                                .foregroundStyle(Theme.shared.accent)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 5) {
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
                                                Text(e.text)
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(Theme.text(0.6))
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    } else {
                        Text(String(localized: "语义检索全部录音的转写片段，再由大模型综合回答。答案下方会列出引用来源，点按可跳到对应录音。"))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.35))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
        .background(AuroraBackground())
        .sheet(item: $jumpTarget) { e in
            if let rec = store.recordings.first(where: { $0.id == e.recordingID }) {
                PlayerView(recording: rec, initialSeekTime: e.time)
                    .environmentObject(store)
                    #if os(iOS)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    #endif
            }
        }
    }

    private func ask() {
        guard !question.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                result = try await KnowledgeQA.answer(question: question, store: store)
            } catch {
                result = KnowledgeQA.Answer(text: String(localized: "出错：\(error.localizedDescription)"))
            }
        }
    }
}
