import Foundation
import AVFoundation
import Speech
import SwiftUI

extension Notification.Name {
    /// Watch / 语音命令 共用：object 为 "start"/"stop"
    static let watchRecordingCommand = Notification.Name("watchRecordingCommand")
}

/// 语音命令控制：监听「开始录音 / 停止录音」免动手。
final class VoiceCommander: ObservableObject {
    @Published var listening = false
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var lastCommand = ""

    func toggle() { listening ? stop() : start() }

    func start() {
        Task { @MainActor in
            // 先拿麦克风权限 + 确认有输入设备，避免无效格式装 tap 崩溃
            guard await AVCaptureDevice.requestAccess(for: .audio) else { return }
            guard AVCaptureDevice.default(for: .audio) != nil else { return }
            guard await SpeechTranscriber.requestPermission() else { return }
            let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            self.request = req
            let input = self.engine.inputNode
            let fmt = input.outputFormat(forBus: 0)
            guard fmt.sampleRate > 0, fmt.channelCount > 0 else { self.request = nil; return }
            self.engine.prepare()
            do {
                input.removeTap(onBus: 0)
                input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buf, _ in
                    req.append(buf)
                }
                try self.engine.start()
            } catch {
                // 模拟器无音频硬件 → 优雅降级
                self.stop()
                return
            }
            self.task = recognizer?.recognitionTask(with: req) { [weak self] result, _ in
                guard let text = result?.bestTranscription.formattedString.lowercased() else { return }
                self?.handle(text)
            }
            self.listening = true
        }
    }

    private func handle(_ text: String) {
        let cmd: String?
        if text.contains("开始录音") { cmd = "start" }
        else if text.contains("停止录音") || text.hasSuffix("停止") { cmd = "stop" }
        else { cmd = nil }
        guard let cmd, cmd != lastCommand else { return }
        lastCommand = cmd
        NotificationCenter.default.post(name: .watchRecordingCommand, object: cmd)
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        request?.endAudio()
        request = nil
        task = nil
        DispatchQueue.main.async { self.listening = false }
    }
}
