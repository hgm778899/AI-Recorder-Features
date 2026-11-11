import Foundation
import SwiftUI

/// 批量处理流水线：转写 → 纪要 → 导出 Markdown。
@MainActor
final class BatchPipeline: ObservableObject {
    @Published var isRunning = false
    @Published var progress = ""

    func run(_ recs: [RecordingStore.Recording], store: RecordingStore, exportDir: URL?) async {
        guard !recs.isEmpty else { return }
        isRunning = true
        defer { isRunning = false }
        let transcriber = SpeechTranscriber()
        var done = 0
        for (i, rec) in recs.enumerated() {
            progress = "(\(i + 1)/\(recs.count)) \(rec.title)"
            var transcript = rec.transcript ?? ""
            if transcript.isEmpty {
                if let out = try? await transcriber.transcribe(url: rec.url) {
                    transcript = out.text
                    store.setTranscript(out.text, segments: out.segments, for: rec)
                }
            }
            guard !transcript.isEmpty else { continue }
            let summary = SummaryEngine.summarize(text: transcript, duration: rec.duration)
            if let dir = exportDir {
                let md = DocumentExporter.markdown(title: rec.title, createdAt: rec.createdAt,
                                                   duration: rec.duration, transcript: transcript, summary: summary,
                                                   template: SummaryTemplateStore.shared.current)
                try? DocumentExporter.exportMarkdown(md, to: dir.appendingPathComponent(rec.baseName + ".md"))
            }
            done += 1
        }
        progress = "完成 \(done)/\(recs.count)"
    }
}
