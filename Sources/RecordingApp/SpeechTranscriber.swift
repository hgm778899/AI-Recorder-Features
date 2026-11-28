import Foundation
import Speech
import AVFoundation

/// 转写结果：全文 + 带时间戳的句子
struct TranscriptionOutput {
    let text: String
    let segments: [TranscriptSegment]
}

/// 本地语音转文字（Apple Speech，端侧识别，不上传）
@MainActor
final class SpeechTranscriber: ObservableObject {
    @Published var isRunning = false
    @Published var statusText = ""

    enum SpeechError: LocalizedError {
        case notAuthorized
        case unavailable
        case empty
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notAuthorized: return String(localized: "语音识别权限被拒绝，请到「系统设置 › 隐私与安全性 › 语音识别」中允许。")
            case .unavailable: return String(localized: "当前设备暂时无法进行语音识别（可能未下载中文语音模型）。")
            case .empty: return String(localized: "这段音频没有识别到文字。")
            case .failed(let m): return m
            }
        }
    }

    static func requestPermission() async -> Bool {
        // 开发预览模式（--demo-*）不请求语音识别权限，避免弹窗遮挡 UI 验证
        if DemoData.isDemo { return false }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status == .authorized)
                }
            }
        default: return false
        }
    }

    /// 转写一个音频文件（language 指定转写语言；.auto 时用设置里的方言/语言偏好）
    func transcribe(url: URL, language: LiveTranscriber.Language = .auto) async throws -> TranscriptionOutput {
        guard await Self.requestPermission() else { throw SpeechError.notAuthorized }

        let locale = language.locale ?? Locale(identifier: TranscriptionPrefs.locale)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            throw SpeechError.unavailable
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.contextualStrings = Hotwords.list
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        if #available(macOS 13.0, iOS 16.0, *) {
            request.addsPunctuation = true
        }

        isRunning = true
        statusText = String(localized: "正在识别…")
        defer {
            isRunning = false
            statusText = ""
        }

        let box = ResumeBox()
        let transcription: SFTranscription = try await withCheckedThrowingContinuation { cont in
            // 超时兜底：识别器因取消/异常不回调时避免 continuation 永久挂起。
            // 用可取消任务，正常完成时取消它，避免识别结束后仍悬挂 60 秒。
            let timeoutTask = Task { [weak box] in
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if box?.tryResume() == true {
                    cont.resume(throwing: SpeechError.failed(String(localized: "识别超时")))
                }
            }
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    timeoutTask.cancel()
                    if box.tryResume() {
                        cont.resume(throwing: SpeechError.failed(error.localizedDescription))
                    }
                    return
                }
                guard let result, result.isFinal else { return }
                timeoutTask.cancel()
                if box.tryResume() {
                    cont.resume(returning: result.bestTranscription)
                }
            }
        }

        let text = transcription.formattedString
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SpeechError.empty
        }
        return TranscriptionOutput(text: text,
                                   segments: Self.makeSegments(from: transcription))
    }

    /// 把逐词结果合并成一句一段（超过 0.9 秒停顿或超过 40 字就断句）
    nonisolated static func makeSegments(from transcription: SFTranscription) -> [TranscriptSegment] {
        var out: [TranscriptSegment] = []
        var buffer = ""
        var start: Double?
        var lastEnd: Double = 0

        for seg in transcription.segments {
            let t = Double(seg.timestamp)
            if start == nil { start = t }

            if !buffer.isEmpty, t - lastEnd > 0.9 {
                out.append(TranscriptSegment(time: start ?? t, text: buffer))
                buffer = ""
                start = t
            }

            buffer += seg.substring
            lastEnd = t + Double(seg.duration)

            if buffer.count >= 40 {
                out.append(TranscriptSegment(time: start ?? t, text: buffer))
                buffer = ""
                start = nil
            }
        }

        if !buffer.isEmpty {
            out.append(TranscriptSegment(time: start ?? lastEnd, text: buffer))
        }
        return out
    }
}

/// 保证 continuation 只被 resume 一次
private final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func tryResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
