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

/// 语音识别到的结构化指令
enum VoiceCommand: Equatable {
    /// 打一个标记（如「标记一下」「记一下」「重点」）
    case marker
    /// 追加一条要点（如「重点是 XXX」）
    case keyPoint(String)
    /// 追加一条待办（如「待办 XXX」「要做 XXX」）
    case actionItem(String)
    /// 追加一条结论（如「结论是 XXX」「决定 XXX」）
    case decision(String)

    /// 用于 UI 展示的简短描述
    var displayText: String {
        switch self {
        case .marker: return String(localized: "标记")
        case .keyPoint(let s): return String(localized: "要点：\(s)")
        case .actionItem(let s): return String(localized: "待办：\(s)")
        case .decision(let s): return String(localized: "结论：\(s)")
        }
    }
}

/// 语音命令控制：监听「开始录音 / 停止录音」以及结构化指令（打点 / 重点 / 待办 / 结论），
/// 免动手整理会议记录。
final class VoiceCommander: ObservableObject {
    @Published var listening = false
    /// 最近一次识别到的结构化指令（用于 UI 提示）
    @Published var lastCommand: VoiceCommand?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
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
            self.lastText = ""
            self.lastTransportCommand = ""
            self.lastFired = nil
        }
    }

    private func handle(_ text: String) {
        // 1) 录音控制命令（原有行为）
        let cmd: String?
        if text.contains("开始录音") { cmd = "start" }
        else if text.contains("停止录音") || text.hasSuffix("停止") { cmd = "stop" }
        else { cmd = nil }
        if let cmd, cmd != lastTransportCommand {
            lastTransportCommand = cmd
            NotificationCenter.default.post(name: .watchRecordingCommand, object: cmd)
        }

        // 2) 结构化指令（只处理变化的部分）
        //
        // 注意：实时识别结果会被修正（可能变短），不能用「已处理长度」做基准 ——
        // 那样一旦变短，后续所有文本都会被判为"没有新增"而永久漏检。
        // 这里改用最长公共前缀：只有真正新增/改写的尾部才会被解析。
        let delta = Self.appendedDelta(old: lastText, new: text)
        lastText = text
        guard !delta.isEmpty,
              let parsed = Self.parseStructureCommand(delta) else { return }

        // 同一指令 2 秒内只触发一次（识别结果反复修正时会重复产出相同 delta）
        if let last = lastFired,
           last.command == parsed,
           Date().timeIntervalSince(last.at) < 2.0 {
            return
        }
        lastFired = (parsed, Date())

        DispatchQueue.main.async {
            self.lastCommand = parsed
            NotificationCenter.default.post(name: .voiceStructureCommand, object: parsed)
        }
    }

    /// 求新增部分：取 new 相对 old 的最长公共前缀之后的子串
    ///
    /// - 若 new 是 old 的延长 → 返回追加部分
    /// - 若 new 被修正（变短/改写）→ 返回改写后的尾部
    static func appendedDelta(old: String, new: String) -> String {
        guard !new.isEmpty else { return "" }
        guard !old.isEmpty else { return new }
        let a = Array(old), b = Array(new)
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        guard i < b.count else { return "" }
        return String(b[i...])
    }

    /// 解析结构化指令
    /// - 「标记一下」「打个标记」「记一下」→ .marker
    /// - 「重点是 XXX」「要点 XXX」→ .keyPoint(XXX)
    /// - 「待办 XXX」「要做 XXX」「记得 XXX」→ .actionItem(XXX)
    /// - 「结论是 XXX」「决定 XXX」「就这么定 XXX」→ .decision(XXX)
    static func parseStructureCommand(_ text: String) -> VoiceCommand? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }

        // 打标记（先判断，因为「标记」本身不含内容）
        let markerWords = ["标记一下", "做个标记", "打个标记", "做标记", "记一下", "标一下"]
        if markerWords.contains(where: { t.contains($0) }) {
            return .marker
        }

        // 重点：重点是 / 重点 / 要点是
        if let payload = extract(after: ["重点是", "要点是", "重点", "要点"], in: t) {
            return .keyPoint(payload)
        }
        // 待办：待办 / 要做 / 记得 / 需要做
        if let payload = extract(after: ["待办是", "待办", "要做的是", "要做", "记得要", "记得"], in: t) {
            return .actionItem(payload)
        }
        // 结论：结论是 / 决定 / 就这么定
        if let payload = extract(after: ["结论是", "结论", "决定是", "决定", "就这么定"], in: t) {
            return .decision(payload)
        }
        return nil
    }

    /// 抽取关键词之后的内容（去掉尾部语气词与标点）
    private static func extract(after keywords: [String], in text: String) -> String? {
        for kw in keywords {
            guard let range = text.range(of: kw) else { continue }
            var payload = String(text[range.upperBound...])
            payload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            payload = payload.trimmingCharacters(in: CharacterSet(charactersIn: "，。！？、,.!?;；:： "))
            // 去掉结尾的语气词
            for filler in ["吧", "啊", "呢", "哦", "了"] where payload.hasSuffix(filler) {
                payload = String(payload.dropLast())
                break
            }
            payload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            // 连接词（如「重点是」后的"是"）不算内容
            if ["是", "为", "就是", "叫"].contains(payload) { continue }
            guard !payload.isEmpty, payload.count <= 200 else { continue }
            return payload
        }
        return nil
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        request?.endAudio()
        request = nil
        task = nil
        lastText = ""
        lastFired = nil
        DispatchQueue.main.async { self.listening = false }
    }
}
