import Foundation
import AVFoundation
import Speech
import SwiftUI

extension Notification.Name {
    /// Watch / 语音命令 共用：object 为 "start"/"stop"
    static let watchRecordingCommand = Notification.Name("watchRecordingCommand")
    /// 语音结构化指令：object 为 VoiceCommand
    static let voiceStructureCommand = Notification.Name("voiceStructureCommand")
}

/// 语音命令控制（开始/停止/结构化指令的监听与执行）。
/// 指令类型与解析逻辑在 `VoiceCommandParser.swift`。
final class VoiceCommander: ObservableObject {
    @Published var listening = false
    /// 最近一次识别到的结构化指令（用于 UI 提示）
    @Published var lastCommand: VoiceCommand?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// inputNode 上是否挂了 tap（removeTap 对没有 tap 的节点会抛异常）
    private var tapInstalled = false
    /// 上一次执行的录音控制命令（用于去重，避免同一句反复触发）
    private var lastTransportCommand = ""
    /// 上一次的完整识别文本（用公共前缀算增量，避免识别结果被修正变短后漏检）
    private var lastText = ""
    /// 最近一次已触发的指令 + 时间（2 秒内相同指令去重）
    private var lastFired: (command: VoiceCommand, at: Date)?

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
                // removeTap 对没有 tap 的节点会抛异常（与 AudioRecorder 相同的坑），先判断再移除
                if self.tapInstalled { input.removeTap(onBus: 0) }
                input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buf, _ in
                    req.append(buf)
                }
                self.tapInstalled = true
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
            self.lastText = ""
            self.lastTransportCommand = ""
            self.lastFired = nil
        }
    }

    private func handle(_ text: String) {
        // 识别回调在私有队列上：命令解析（纯函数）在此做，
        // 可变状态读取与发布用主队列串行化，避免与 start()/stop() 竞争
        let cmd: String?
        if text.contains("开始录音") { cmd = "start" }
        else if text.contains("停止录音") || text.hasSuffix("停止") { cmd = "stop" }
        else { cmd = nil }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.listening else { return }   // 已停止：丢弃迟到的识别结果

            // 1) 录音控制命令（去重，避免同一句反复触发）
            if let cmd, cmd != self.lastTransportCommand {
                self.lastTransportCommand = cmd
                NotificationCenter.default.post(name: .watchRecordingCommand, object: cmd)
            }

            // 2) 结构化指令（只处理变化的部分）
            //
            // 注意：实时识别结果会被修正（可能变短），不能用「已处理长度」做基准 ——
            // 那样一旦变短，后续所有文本都会被判为"没有新增"而永久漏检。
            // 这里改用最长公共前缀：只有真正新增/改写的尾部才会被解析。
            let delta = Self.appendedDelta(old: self.lastText, new: text)
            self.lastText = text
            guard !delta.isEmpty,
                  let parsed = Self.parseStructureCommand(delta) else { return }

            // 同一指令 2 秒内只触发一次（识别结果反复修正时会重复产出相同 delta）
            if let last = self.lastFired,
               last.command == parsed,
               Date().timeIntervalSince(last.at) < 2.0 {
                return
            }
            self.lastFired = (parsed, Date())

            self.lastCommand = parsed
            NotificationCenter.default.post(name: .voiceStructureCommand, object: parsed)
        }
    }

    /// 求新增部分：取 new 相对 old 的最长公共前缀之后的子串
    ///
    /// - 若 new 是 old 的延长 → 返回追加部分
    /// - 若 new 被修正（变短/改写）→ 返回改写后的尾部
    static func appendedDelta(old: String, new: String) -> String {
        IncrementalText.appendedDelta(old: old, new: new)
    }

    /// 解析结构化指令（实现在 VoiceCommandParser，纯逻辑便于测试）
    static func parseStructureCommand(_ text: String) -> VoiceCommand? {
        VoiceCommandParser.parse(text)
    }

    func stop() {
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        task?.cancel()
        request?.endAudio()
        request = nil
        task = nil
        lastText = ""
        lastFired = nil
        listening = false
    }
}
