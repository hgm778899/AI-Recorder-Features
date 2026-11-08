import SwiftUI
import Translation

/// 实时翻译字幕（iOS 18 / macOS 15+，系统 Translation 框架，端侧）。
@available(iOS 18.0, macOS 15.0, *)
struct TranslatedCaption: View {
    let source: String
    let targetCode: String
    var sourceCode: String = "zh-Hans"

    @State private var translated = ""
    @State private var config: TranslationSession.Configuration?

    var body: some View {
        Text(translated.isEmpty ? "翻译中…" : translated)
            .font(.system(size: 12))
            .foregroundStyle(.cyan.opacity(0.8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .translationTask(config) { session in
                do {
                    let resp = try await session.translate(source)
                    translated = resp.targetText
                } catch {
                    translated = ""
                }
            }
            .onAppear { refresh() }
            .onChange(of: source) { _, _ in refresh() }
            .onChange(of: targetCode) { _, _ in refresh() }
    }

    private func refresh() {
        config = TranslationSession.Configuration(
            source: Locale.Language(identifier: sourceCode),
            target: Locale.Language(identifier: targetCode)
        )
    }
}
