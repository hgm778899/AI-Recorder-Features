import SwiftUI

/// 跨录音知识库问答（RAG）界面。
struct KnowledgeQAView: View {
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var answer = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("问所有录音", systemImage: "books.vertical.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.white.opacity(0.4))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                TextField("如：上季度所有会议里关于预算的结论？", text: $question)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.white.opacity(0.06), in: Capsule())
                    .onSubmit { ask() }
                Button { ask() } label: {
                    Image(systemName: busy ? "hourglass" : "arrow.up.circle.fill")
                        .font(.system(size: 24)).foregroundStyle(.purple)
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            ScrollView {
                Text(answer.isEmpty ? "语义检索全部转写，再由大模型综合回答。" : answer)
                    .font(.system(size: 12))
                    .foregroundStyle(answer.isEmpty ? .white.opacity(0.3) : .white.opacity(0.88))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        .frame(width: 440, height: 420)
        .background(Color(red: 0.06, green: 0.05, blue: 0.12))
    }

    private func ask() {
        guard !question.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do { answer = try await KnowledgeQA.answer(question: question, store: store) }
            catch { answer = "出错：\(error.localizedDescription)" }
        }
    }
}
