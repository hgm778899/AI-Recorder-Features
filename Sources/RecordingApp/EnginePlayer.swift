import AVFoundation
import SwiftUI

/// 基于 AVAudioEngine 的播放器：支持倍速 + 音调偏移（变声）
final class EnginePlayer: NSObject, ObservableObject, @unchecked Sendable {
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    /// 播放到结尾时回调（供循环等逻辑使用）
    var onFinished: (() -> Void)?

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let pitchUnit = AVAudioUnitTimePitch()

    private var file: AVAudioFile?
    private var duration: Double = 0
    private var baseTime: Double = 0
    private var ticker: DispatchSourceTimer?

    override init() {
        super.init()
        engine.attach(playerNode)
        engine.attach(pitchUnit)
        engine.connect(playerNode, to: pitchUnit, format: nil)
        engine.connect(pitchUnit, to: engine.mainMixerNode, format: nil)
    }

    var totalDuration: Double { duration }

    /// 播放前确保音频会话可用。
    ///
    /// 录音结束后 `AVAudioSession` 会被 `setActive(false)`；不重新激活会出现
    /// 「进度条在走、但没有声音」。录音时类别是 `.playAndRecord`，播放前也要切回
    /// `.playback`，否则会路由到听筒且音量很小。
    private func activateAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback {
            if engine.isRunning { engine.stop() }
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setActive(true)
        #endif
    }

    /// 启动引擎；采样率变化（录音 48k ↔ 播放 44.1k）导致启动失败时重连音频图
    private func ensureEngineRunning() throws {
        guard !engine.isRunning else { return }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            engine.stop()
            engine.disconnectNodeOutput(playerNode)
            engine.disconnectNodeOutput(pitchUnit)
            engine.connect(playerNode, to: pitchUnit, format: nil)
            engine.connect(pitchUnit, to: engine.mainMixerNode, format: nil)
            engine.prepare()
            try engine.start()
        }
    }

    func load(url: URL) throws {
        activateAudioSession()
        let f = try AVAudioFile(forReading: url)
        file = f
        let sr = f.processingFormat.sampleRate
        duration = sr > 0 ? Double(f.length) / sr : 0
        try ensureEngineRunning()
    }

    func play(rate: Float, pitch: Float) {
        guard file != nil else { return }
        activateAudioSession()
        try? ensureEngineRunning()
        pitchUnit.rate = max(0.5, min(3, rate))
        pitchUnit.pitch = max(-1200, min(1200, pitch))
        if isPlaying {
            // 正在播放时改倍速/变声：pitchUnit 参数实时生效，无需重新调度
            startTicker()
            return
        }
        // 首次播放或暂停后恢复：先清空播放器队列。
        // 暂停时 playerNode.pause() 保留了已调度的片段，直接追加调度会从
        // 当前位置再播一遍到结尾（尾部音频重复播放）。
        playerNode.stop()
        scheduleRemainder(from: baseTime)
        playerNode.play()
        isPlaying = true
        startTicker()
    }

    func pause() {
        guard isPlaying else { return }
        currentTime = readTime()
        baseTime = currentTime
        playerNode.pause()
        isPlaying = false
        stopTicker()
    }

    func stop() {
        playerNode.stop()
        isPlaying = false
        stopTicker()
    }

    func seek(to time: Double) {
        guard duration > 0 else { return }
        baseTime = min(max(0, time), max(0, duration - 0.05))
        currentTime = baseTime
        if isPlaying {
            playerNode.stop()
            scheduleRemainder(from: baseTime)
            playerNode.play()
        }
    }

    func shutdown() {
        playerNode.stop()
        stopTicker()
        engine.stop()
    }

    /// 从指定时间播到结尾；播完回调
    private func scheduleRemainder(from time: Double) {
        guard let file else { return }
        let startFrame = AVAudioFramePosition(time * file.processingFormat.sampleRate)
        let remaining = max(0, AVAudioFramePosition(file.length) - startFrame)
        guard remaining > 0 else { return }
        file.framePosition = startFrame
        playerNode.scheduleSegment(file,
                                   startingFrame: startFrame,
                                   frameCount: AVAudioFrameCount(remaining),
                                   at: nil) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = false
                self.currentTime = self.duration
                self.stopTicker()
                self.onFinished?()
            }
        }
    }

    private func readTime() -> Double {
        guard let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime) else {
            return baseTime
        }
        return baseTime + Double(playerTime.sampleTime) / playerTime.sampleRate
    }

    private func startTicker() {
        stopTicker()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            if self.isPlaying {
                self.currentTime = min(self.duration, self.readTime())
            }
        }
        t.resume()
        ticker = t
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }
}
