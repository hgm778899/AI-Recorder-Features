import Foundation
import Speech
import AVFoundation

/// 实时字幕引擎：录音时实时识别语音，显示在悬浮卡片上
/// 录音结束后把最终文本和时间戳段落写入录音元数据
final class LiveTranscriber: ObservableObject, @unchecked Sendable, TeleprompterSource {

    enum Language: String, CaseIterable, Identifiable {
        case chinese = "zh-CN"
        case english = "en-US"
        case japanese = "ja-JP"
        case korean = "ko-KR"
        case auto = "auto"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .chinese: return String(localized: "中文")
            case .english: return "English"
            case .japanese: return String(localized: "日本語")
            case .korean: return "한국어"
            case .auto:    return String(localized: "自动")
            }
        }

        var locale: Locale? {
            guard self != .auto else { return nil }
            return Locale(identifier: rawValue)
        }
    }

    enum LiveError: LocalizedError {
        case notAuthorized
        case unavailable
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return String(localized: "语音识别权限被拒绝，请到「系统设置 › 隐私与安全性 › 语音识别」中允许。")
            case .unavailable:
                return String(localized: "当前设备暂时无法进行语音识别（可能未下载语言模型）。")
            case .failed(let m):
                return m
            }
        }
    }

    // MARK: - 发布状态
    @Published var isActive = false
    @Published var partialText: String = ""
    @Published var finalText: String = ""
    @Published var finalSegments: [TranscriptSegment] = []
    @Published var selectedLanguage: Language = .chinese
    @Published var errorMessage: String?

    // MARK: - 内部状态
    private let lock = NSLock()
    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var isStopping = false
    private var taskFinished = false
    private var isActiveFlag = false
    private var accumulatedText = ""
    private var collectedSegments: [TranscriptSegment] = []

    // 讯飞方言模式（真流式会话）
    private var xfMode = false
    private var xfStopping = false
    private var xfFinished = false
    private var xfSession: XFYunLiveSession?
    private var xfStartDate = Date()

    // 自建服务器 / 端侧离线模式（滚动分块）
    private var rollMode = false
    private var rollStopping = false
    private var rollFinished = false
    private var rollPending: [Int16] = []
    private var rollConsumed = 0
    private var rollTask: Task<Void, Never>?

    // MARK: - 权限
    func requestPermission() async -> Bool {
        // 无头/快照模式下跳过，避免 TCC 崩溃
        if ProcessInfo.processInfo.environment["SNAPSHOT"] != nil ||
           CommandLine.arguments.contains("--snapshot-window") {
            return false
        }
        return await SpeechTranscriber.requestPermission()
    }

    // MARK: - 开始（无权限时优雅降级，不崩溃）
    func start() async {
        // 讯飞方言引擎：走云端，无需本地语音识别权限
        let xfConfigured = await MainActor.run { XFYunASR.shared.isConfigured }
        if TranscriptionPrefs.engine == "xfyun" && xfConfigured {
            if await MainActor.run(body: { ASRRouter.isProbablyOffline }) {
                await MainActor.run { self.errorMessage = String(localized: "当前无网络，实时字幕需要联网") }
                return
            }
            await startXF()
            return
        }

        // 自建服务器：检查网络
        let customConfigured = await MainActor.run { CustomASR.shared.isConfigured }
        if TranscriptionPrefs.engine == "custom" && customConfigured {
            if await MainActor.run(body: { ASRRouter.isProbablyOffline }) {
                await MainActor.run { self.errorMessage = String(localized: "当前无网络，实时字幕需要联网") }
                return
            }
            await startRolling()
            return
        }

        // 端侧离线：无需网络
        let localReady = await MainActor.run { LocalASR.shared.isReady }
        if TranscriptionPrefs.engine == "local" && localReady {
            await startRolling()
            return
        }

        // 先检查权限状态，避免 TCC 硬崩溃
        let status = SFSpeechRecognizer.authorizationStatus()
        if status != .authorized {
            if status == .denied || status == .restricted {
                await MainActor.run { self.errorMessage = LiveError.notAuthorized.errorDescription }
                return
            }
            // notDetermined: 请求权限，若用户拒绝则降级
            let granted = await SpeechTranscriber.requestPermission()
            if !granted {
                await MainActor.run { self.errorMessage = LiveError.notAuthorized.errorDescription }
                return
            }
        }

        let locale = selectedLanguage.locale ?? Locale(identifier: "zh-CN")
        guard let recognizer = SFSpeechRecognizer(locale: locale),
              recognizer.isAvailable else {
            await MainActor.run { self.errorMessage = LiveError.unavailable.errorDescription }
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.contextualStrings = Hotwords.list
        if #available(macOS 13.0, iOS 16.0, *) {
            req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            req.addsPunctuation = true
        }

        let task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            self?.handleResult(result, error)
        }

        lock.withLock {
            self.recognizer = recognizer
            self.request = req
            self.recognitionTask = task
            self.isStopping = false
            self.taskFinished = false
            self.isActiveFlag = true
            self.accumulatedText = ""
            self.collectedSegments = []
        }

        await MainActor.run {
            self.isActive = true
            self.errorMessage = nil
            self.partialText = ""
            self.finalText = ""
            self.finalSegments = []
        }
    }

    // MARK: - 喂音频
    nonisolated func feed(buffer: AVAudioPCMBuffer) {
        lock.lock()
        if xfMode {
            if isActiveFlag, let session = xfSession,
               let converted = Self.convertToSpeechFormat(buffer),
               let ch = converted.floatChannelData?[0] {
                let n = Int(converted.frameLength)
                var samples: [Int16] = []
                samples.reserveCapacity(n)
                for i in 0..<n {
                    let v = max(-1, min(1, ch[i]))
                    samples.append(Int16(v * 32767))
                }
                session.feed(samples)
            }
            lock.unlock()
            return
        }
        if rollMode {
            if isActiveFlag, let converted = Self.convertToSpeechFormat(buffer),
               let ch = converted.floatChannelData?[0] {
                let n = Int(converted.frameLength)
                rollPending.reserveCapacity(rollPending.count + n)
                for i in 0..<n {
                    rollPending.append(Int16(max(-1, min(1, ch[i])) * 32767))
                }
            }
            lock.unlock()
            return
        }
        guard isActiveFlag, let req = request else {
            lock.unlock()
            return
        }
        if let converted = Self.convertToSpeechFormat(buffer) {
            req.append(converted)
        }
        lock.unlock()
    }

    // MARK: - 停止
    func stop() async -> (text: String, segments: [TranscriptSegment]) {
        let isXF = lock.withLock { xfMode }
        if isXF {
            lock.withLock { xfStopping = true }
            lock.withLock { xfSession }?.stop()
            // 等待尾部音频识别完成（云端往返，给足时间）
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline {
                if lock.withLock({ xfFinished }) { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            let (text, segments) = lock.withLock { (accumulatedText, collectedSegments) }
            cleanup()
            return (text, segments)
        }

        let isRoll = lock.withLock { rollMode }
        if isRoll {
            lock.withLock { rollStopping = true }
            let deadline = Date().addingTimeInterval(30.0)
            while Date() < deadline {
                if lock.withLock({ rollFinished }) { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            let (text, segments) = lock.withLock { (accumulatedText, collectedSegments) }
            cleanup()
            return (text, segments)
        }

        lock.withLock {
            isStopping = true
            request?.endAudio()
        }

        // 等待最终结果（最多 2 秒）
        let deadline = Date().addingTimeInterval(2.0)
        while !taskFinished && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }

        let (text, segments) = lock.withLock {
            (accumulatedText, collectedSegments)
        }

        cleanup()
        return (text, segments)
    }

    // MARK: - 讯飞方言实时模式（真流式）
    private func startXF() async {
        let creds = await MainActor.run {
            XFYunASR.shared.loadStoredCredentials()
            return (XFYunASR.shared.appId, XFYunASR.shared.apiKey, XFYunASR.shared.apiSecret,
                    HotwordStore.shared.dhwValue)
        }
        let session = XFYunLiveSession(appId: creds.0, apiKey: creds.1, apiSecret: creds.2,
                                       hotwords: creds.3)
        session.onPartial = { [weak self] text in
            DispatchQueue.main.async { self?.partialText = text }
        }
        session.onSegment = { [weak self] text in
            guard let self, !text.isEmpty else { return }
            let t = Date().timeIntervalSince(self.xfStartDate)
            let (ft, fs) = self.lock.withLock { () -> (String, [TranscriptSegment]) in
                self.accumulatedText += text
                self.collectedSegments.append(TranscriptSegment(time: t, text: text))
                return (self.accumulatedText, self.collectedSegments)
            }
            DispatchQueue.main.async {
                self.partialText = ""
                self.finalText = ft
                self.finalSegments = fs
            }
        }
        session.onError = { [weak self] msg in
            DispatchQueue.main.async { self?.errorMessage = msg }
        }
        session.onFinish = { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.xfFinished = true }
        }
        lock.withLock {
            xfMode = true
            xfStopping = false
            xfFinished = false
            xfSession = session
            xfStartDate = Date()
            isActiveFlag = true
            accumulatedText = ""
            collectedSegments = []
        }
        await MainActor.run {
            self.isActive = true
            self.errorMessage = nil
            self.partialText = ""
            self.finalText = ""
            self.finalSegments = []
        }
        session.start()
    }

    // MARK: - 自建/端侧滚动分块实时模式
    private func startRolling() async {
        lock.withLock {
            rollMode = true
            rollStopping = false
            rollFinished = false
            rollPending = []
            rollConsumed = 0
            isActiveFlag = true
            accumulatedText = ""
            collectedSegments = []
        }
        await MainActor.run {
            self.isActive = true
            self.errorMessage = nil
            self.partialText = ""
            self.finalText = ""
            self.finalSegments = []
        }
        rollTask = Task { @MainActor [weak self] in
            await self?.rollLoop()
        }
    }

    @MainActor
    private func rollLoop() async {
        defer { lock.withLock { rollFinished = true } }
        let chunkSamples = 16000 * 5   // 5s 一块
        while true {
            while true {
                let (count, stopping, active) = lock.withLock { (rollPending.count, rollStopping, isActiveFlag) }
                if !active { return }
                if count >= chunkSamples || stopping { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            let (samples, stopping, segTime) = lock.withLock { () -> ([Int16], Bool, Double) in
                let s = rollPending
                rollPending = []
                let t = Double(rollConsumed) / 16000.0
                rollConsumed += s.count
                return (s, rollStopping, t)
            }
            if !samples.isEmpty {
                partialText = ASRRouter.busyLabel
                let wav = ASRAudio.wav(samples: samples)
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("live_\(UUID().uuidString).wav")
                try? wav.write(to: tmp)
                let text = (try? await ASRRouter.transcribe(url: tmp)) ?? ""
                try? FileManager.default.removeItem(at: tmp)
                if !text.isEmpty {
                    let (ft, fs) = lock.withLock { () -> (String, [TranscriptSegment]) in
                        accumulatedText += text
                        collectedSegments.append(TranscriptSegment(time: segTime, text: text))
                        return (accumulatedText, collectedSegments)
                    }
                    partialText = ""
                    finalText = ft
                    finalSegments = fs
                } else {
                    partialText = ""
                }
            }
            if stopping { break }
        }
    }

    // MARK: - 结果处理
    private func handleResult(_ result: SFSpeechRecognitionResult?, _ error: Error?) {
        if let error {
            DispatchQueue.main.async { [weak self] in
                self?.errorMessage = error.localizedDescription
            }
            lock.lock()
            if isStopping { taskFinished = true }
            lock.unlock()
            return
        }

        guard let result else { return }

        if result.isFinal {
            let transcription = result.bestTranscription
            let text = transcription.formattedString

            lock.lock()
            accumulatedText += text
            collectedSegments.append(contentsOf: SpeechTranscriber.makeSegments(from: transcription))
            let finalText = accumulatedText
            let finalSegments = collectedSegments
            let wasStopping = isStopping
            if wasStopping { taskFinished = true }
            lock.unlock()

            DispatchQueue.main.async { [weak self] in
                self?.partialText = ""
                self?.finalText = finalText
                self?.finalSegments = finalSegments
            }
        } else {
            let text = result.bestTranscription.formattedString
            DispatchQueue.main.async { [weak self] in
                self?.partialText = text
            }
        }
    }

    // MARK: - 清理
    private func cleanup() {
        lock.lock()
        recognitionTask?.cancel()
        recognitionTask = nil
        request = nil
        recognizer = nil
        isStopping = false
        isActiveFlag = false
        xfMode = false
        xfStopping = false
        xfFinished = false
        let session = xfSession
        xfSession = nil
        rollMode = false
        rollStopping = false
        rollFinished = false
        rollPending = []
        let rTask = rollTask
        rollTask = nil
        lock.unlock()

        session?.cancel()
        rTask?.cancel()

        DispatchQueue.main.async { [weak self] in
            self?.isActive = false
            self?.partialText = ""
        }
    }

    // MARK: - 格式转换：任意采样率/声道 → 16kHz mono float32
    static func convertToSpeechFormat(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                               sampleRate: 16000, channels: 1,
                                               interleaved: false) else {
            return nil
        }

        // 已经是目标格式
        if buffer.format.sampleRate == 16000 && buffer.format.channelCount == 1 {
            return buffer
        }

        let ratio = 16000.0 / buffer.format.sampleRate
        let targetFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
        guard targetFrames > 0 else { return nil }

        guard let target = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: targetFrames) else {
            return nil
        }
        target.frameLength = targetFrames

        guard let src = buffer.floatChannelData, let dst = target.floatChannelData else { return nil }

        let srcFrames = Int(buffer.frameLength)
        let dstFrames = Int(targetFrames)
        let srcChannels = Int(buffer.format.channelCount)

        for i in 0..<dstFrames {
            let srcIdx = Double(i) / ratio
            let i0 = min(Int(srcIdx), srcFrames - 1)
            let i1 = min(i0 + 1, srcFrames - 1)
            let frac = Float(srcIdx - Double(i0))

            var sample: Float = 0
            for ch in 0..<srcChannels {
                sample += src[ch][i0] * (1 - frac) + src[ch][i1] * frac
            }
            sample /= Float(srcChannels)
            dst[0][i] = sample
        }

        return target
    }
}
