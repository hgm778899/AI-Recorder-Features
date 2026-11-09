import Foundation
import SwiftUI

/// v3.0 智能流水线：转写 → 纪要 → 自动命名 → 自动标签 → 情绪。
/// 本地优先（SummaryEngine 纯端侧），转写走当前选定引擎（ASRRouter）。
@MainActor
enum SmartPipeline {

    struct Result {
        var transcript: String = ""
        var summary: MeetingSummary = MeetingSummary()
        var named = false
        var tagged = 0
    }

    /// 对单条录音跑全流程，结果写回 store。
    @discardableResult
    static func process(_ rec: RecordingStore.Recording, store: RecordingStore) async -> Result {
        var result = Result()

        // 1. 转写（若已有则跳过）
        var transcript = rec.transcript ?? ""
        var segments = rec.segments
        if transcript.isEmpty {
            if ASRRouter.useNonApple {
                if let t = try? await ASRRouter.transcribe(url: rec.url), !t.isEmpty {
                    transcript = t
                    segments = [TranscriptSegment(time: 0, text: t)]
                }
            } else {
                let tr = SpeechTranscriber()
                if let out = try? await tr.transcribe(url: rec.url) {
                    transcript = out.text
                    segments = out.segments
                }
            }
            if !transcript.isEmpty {
                store.setTranscript(transcript, segments: segments, for: rec)
            }
        }
        result.transcript = transcript
        guard !transcript.isEmpty else { return result }

        // 2. 纪要（端侧抽取式，快速可靠）
        let summary = SummaryEngine.summarize(text: transcript, duration: rec.duration)
        result.summary = summary

        // 3. 自动命名
        store.applyAutoTitle(rec)
        result.named = true

        // 4. 自动标签（关键词）
        var added = 0
        for kw in summary.keywords.prefix(4) where !kw.isEmpty {
            store.addTag(kw, for: rec)
            added += 1
        }
        result.tagged = added

        // 5. 情绪（本地关键词估算，不联网）
        let sentiment = await AIExtras.analyzeSentiment(transcript)
        store.setMood(sentiment.label, for: rec)

        return result
    }

    /// 批量智能处理，返回成功数。
    static func processBatch(_ recs: [RecordingStore.Recording], store: RecordingStore,
                             onProgress: ((String) -> Void)? = nil) async -> Int {
        var done = 0
        for (i, rec) in recs.enumerated() {
            onProgress?("(\(i + 1)/\(recs.count)) \(rec.title)")
            let r = await process(rec, store: store)
            if !r.transcript.isEmpty { done += 1 }
        }
        return done
    }
}