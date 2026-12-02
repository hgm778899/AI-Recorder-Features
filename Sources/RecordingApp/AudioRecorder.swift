@preconcurrency import AVFoundation
import CoreMedia
import AudioToolbox
import Accelerate
import SwiftUI

/// 高频电平数据（波形/电平条）单独发布，
/// 避免录音时每帧都让整个界面失效重绘。
final class MeterModel: ObservableObject {
    @Published var level: Float = 0
    @Published var peak: Float = 0
    @Published var waveform: [Float]

    init(barCount: Int) {
        waveform = Array(repeating: 0, count: barCount)
    }
}

/// 录音引擎
/// 设计要点：
/// 1. AVCaptureSession 的 start/stopRunning 全部在后台串行队列，不阻塞主线程
/// 2. 音频回调只算 RMS + 写文件，不碰 SwiftUI
/// 3. 电平用 30fps 定时器刷新，且只驱动轻量视图
/// 4. 按设备真实采样率/声道数建文件，蓝牙设备不会变速变调
final class AudioRecorder: NSObject, ObservableObject, @unchecked Sendable {

    // MARK: - 低频发布状态（仅在主线程写）
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var activeDeviceName: String = ""
    @Published var selectedDeviceUID: String = "" {
        didSet {
            guard !selectedDeviceUID.isEmpty else { return }
            UserDefaults.standard.set(selectedDeviceUID, forKey: Self.deviceUIDKey)
        }
    }

    /// 记住用户上次选择的输入设备
    private static let deviceUIDKey = "recorder.deviceUID"
    @Published var errorMessage: String?
    @Published var durationSeconds: Double = 0
    /// 录音过程中打的标记（秒）
    @Published var markers: [Double] = []
    /// 结构化标记（带名称 / 分组），与 `markers` 同步
    @Published var markerItems: [RecordingMarker] = []
    /// 是否正在削波（爆音预警）
    @Published var isClipping = false
    /// 实时自动增益控制（稳音量）
    @Published var enableAGC = false
    /// 输入设备意外断开事件
    @Published var inputLostEvent: InputLostEvent?

    struct InputLostEvent: Identifiable {
        public let id = UUID()
        let savedURL: URL?
        let lostDeviceName: String
        let fallbackUID: String?
    }

    /// 高频数据源
    let meter: MeterModel

    // MARK: - 内部状态
    private let sessionQueue = DispatchQueue(label: "app.recorder.session")
    private let captureQueue = DispatchQueue(label: "app.recorder.capture", qos: .userInitiated)
    private let stateLock = NSLock()

    private var session: AVCaptureSession?
    private var deviceInput: AVCaptureDeviceInput?
    private var audioOutput: AVCaptureAudioDataOutput?

    /// iOS 采集走 AVAudioEngine（AVCaptureSession 在真机上出现「会话在跑但收不到采样块」）
    private var audioEngine: AVAudioEngine?
    /// 采集回调计数（诊断：区分「回调没来」和「回调来了但样本为 0」）
    private var captureCallbackCount = 0
    private var lastCaptureAt: TimeInterval = 0
    private var captureFormatDescription: String = ""
    /// installTap 是否已挂上（removeTap 对没有 tap 的节点会抛异常）
    private var engineTapInstalled = false

    private var audioFile: AVAudioFile?
    private var audioFileFramePosition: AVAudioFramePosition = 0
    private var recordingURL: URL?

    private var recordingFlag = false
    private var pausedFlag = false
    /// stop() 正在收尾：期间禁止 start()，否则旧清理会清掉新会话
    private var stoppingFlag = false
    private var latestLevel: Float = 0
    /// 静音判定专用的平滑电平包络（抗底噪抖动）
    private var silenceEnvelope = LevelEnvelope()
    private var clippedAt: TimeInterval = 0
    private var agcGain: Float = 1.0
    private var waveformBuffer: [Float] = []
    private let maxBars = 72

    /// 录音时钟：暂停期间不计时（时长 / 标记点 / 自动停止都依赖它）
    private var clock = RecordingClock()
    private var lastWholeSecond: Int = -1
    private var uiTimer: DispatchSourceTimer?

    /// 窗口不可见/最小时置为 true：只保留 1Hz 时长刷新，彻底停掉电平重绘
    private(set) var uiThrottled = false

    func setUIThrottled(_ value: Bool) {
        guard uiThrottled != value else { return }
        uiThrottled = value
        if isRecording { startUiTimer() }
    }

    /// 写盘失败报警状态机（磁盘满 / 权限异常时避免静默丢数据）
    private var writeFailures = WriteFailureTracker()

    /// 复用写入缓冲，避免每个音频块都重新分配
    private var reusableBuffer: AVAudioPCMBuffer?
    private var reusableCapacity: AVAudioFrameCount = 0
    private var activityToken: NSObjectProtocol?
    #if os(iOS)
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// 当前暂停是否由系统中断触发（避免中断结束后覆盖用户手动暂停）
    private var pausedByInterruption = false
    #endif
    private var disconnectObserver: Any?
    #if os(iOS)
    private var interruptionObserver: NSObjectProtocol?
    #endif
    /// 高通滤波器（去除电流声/直流偏移，各声道状态独立）
    private var highpass = HighpassFilter()
    /// 上一次电平包络更新的时刻（与诊断用的 lastCaptureAt 分开，避免 dt 恒为 0）
    private var lastEnvelopeAt: TimeInterval = 0

    /// 实时字幕引擎（录音时由上层注入，captureOutput 自动喂音频）
    weak var liveTranscriber: LiveTranscriber?

    // MARK: - 定时 / 自动分段
    @Published var autoStopAfter: TimeInterval?
    @Published var segmentEvery: TimeInterval?
    @Published var segmentBySilence: Bool = false
    @Published var silenceDuration: TimeInterval = 2.0
    @Published var segmentsSaved: Int = 0
    @Published var nextSegmentIn: TimeInterval = 0
    @Published var willStopAt: Date?

    /// 自动停止 / 自动分段的判定状态机
    private var autoPolicy = AutoStopPolicy()
    /// 暂停时暂存「自动停止」的剩余时间，恢复后重新换算成绝对时间
    private var willStopRemaining: TimeInterval?

    /// 自动分段触发回调（RecorderView 中处理停止→保存→重启）
    var onAutoSegment: (() -> Void)?
    /// 自动停止触发回调
    var onAutoStop: (() -> Void)?

    override init() {
        meter = MeterModel(barCount: 72)
        super.init()

        // 恢复上次选择的输入设备；设备暂时不可用时保留 UID，
        // 由 DeviceSelector 在设备列表刷新后决定回退。
        if let savedUID = UserDefaults.standard.string(forKey: Self.deviceUIDKey), !savedUID.isEmpty {
            selectedDeviceUID = savedUID
            if let saved = Self.discoverDevices().first(where: { $0.uniqueID == savedUID }) {
                activeDeviceName = saved.localizedName
            }
        }

        disconnectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let device = note.object as? AVCaptureDevice,
                  self.isRecording,
                  device.uniqueID == self.selectedDeviceUID else { return }
            self.handleInputLost(lostName: device.localizedName)
        }

        #if os(iOS)
        // 来电 / 闹钟等系统中断：先暂停落盘，结束后按系统建议恢复
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                guard self.isRecording, !self.isPaused else { return }
                #if os(iOS)
                self.pausedByInterruption = true
                #endif
                self.pause()
            case .ended:
                let opts = AVAudioSession.InterruptionOptions(
                    rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                #if os(iOS)
                guard opts.contains(.shouldResume), self.isRecording, self.isPaused,
                      self.pausedByInterruption else { return }
                #else
                guard opts.contains(.shouldResume), self.isRecording, self.isPaused else { return }
                #endif
                self.resume()
            @unknown default:
                break
            }
        }
        #endif
    }

    deinit {
        stopUiTimer()
        #if os(iOS)
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let engine = audioEngine {
            if engineTapInstalled { engine.inputNode.removeTap(onBus: 0) }
            engine.stop()
        }
        #endif
        if let disconnectObserver {
            NotificationCenter.default.removeObserver(disconnectObserver)
        }
    }

    /// 输入设备断开：保存已录内容并抛出事件，由上层决定是否续录
    private func handleInputLost(lostName: String) {
        let fallback = AudioRecorder.discoverDevices().first { $0.uniqueID != selectedDeviceUID }
        Task {
            let saved = await stop()
            await MainActor.run {
                self.inputLostEvent = InputLostEvent(
                    savedURL: saved,
                    lostDeviceName: lostName,
                    fallbackUID: fallback?.uniqueID
                )
            }
        }
    }

    // MARK: - 权限
    func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    cont.resume(returning: granted)
                }
            }
        default: return false
        }
    }

    /// 剩余可用磁盘空间（字节）
    static func availableDiskSpace() -> Int64? {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: - 设备列表
    static func discoverDevices() -> [AVCaptureDevice] {
        let ds = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return ds.devices
    }

    // MARK: - 开始录音
    func start(device: AVCaptureDevice, to url: URL, continuing: Bool = false) async throws {
        guard !isRecording else { return }

        // 上一段可能还在收尾（停止采集 / 关闭文件 / 停用 AudioSession）。
        // 若此时直接开始，旧 stop 的清理会把新会话的资源置空，录音会静默失败。
        var waited: UInt64 = 0
        while stateLock.withLock({ stoppingFlag }) {
            guard waited < 2_000_000_000 else { throw RecorderError.busy }
            try? await Task.sleep(nanoseconds: 20_000_000)
            waited += 20_000_000
        }

        guard await requestPermission() else { throw RecorderError.permissionDenied }

        // iOS: 配置 AVAudioSession（录音模式，不要 .mixWithOthers ——
        // 混合模式下采集端可能拿不到麦克风，表现为会话在跑但永远收不到采样块）
        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playAndRecord, mode: .measurement,
                                      options: [.allowBluetoothHFP, .defaultToSpeaker])
        try? audioSession.setPreferredSampleRate(48000)
        try? audioSession.setPreferredIOBufferDuration(0.02)
        try? audioSession.setActive(true)
        #endif

        let cafURL = url.deletingPathExtension().appendingPathExtension("caf")

        #if os(iOS)
        // AVAudioEngine + installTap：iOS 上最稳的采集方式
        try await startEngineCapture(device: device, to: cafURL)
        #else
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: RecorderError.noDevice)
                    return
                }
                do {
                    let session = AVCaptureSession()

                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { throw RecorderError.cannotAddInput }
                    session.addInput(input)

                    let output = AVCaptureAudioDataOutput()
                    output.setSampleBufferDelegate(self, queue: self.captureQueue)
                    guard session.canAddOutput(output) else { throw RecorderError.cannotAddOutput }
                    session.addOutput(output)

                    self.stateLock.lock()
                    self.waveformBuffer.removeAll(keepingCapacity: true)
                    self.latestLevel = 0
                    self.silenceEnvelope.reset()
                    self.lastCaptureAt = 0
                    self.lastEnvelopeAt = 0
                    self.agcGain = 1.0
                    self.highpass.reset()
                    self.writeFailures.reset()
                    self.recordingURL = cafURL
                    self.audioFile = nil              // 首个采样块到达时按真实格式创建
                    self.audioFileFramePosition = 0
                    self.recordingFlag = true
                    self.pausedFlag = false
                    self.session = session
                    self.deviceInput = input
                    self.audioOutput = output
                    self.stateLock.unlock()

                    session.startRunning()            // 阻塞调用，放在后台
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        #endif

        await MainActor.run {
            self.isRecording = true
            self.isPaused = false
            self.durationSeconds = 0
            self.markers = []
            self.markerItems = []
            self.isClipping = false
            self.lastWholeSecond = -1
            self.clock.start(at: Date().timeIntervalSince1970)
            self.activeDeviceName = device.localizedName
            self.selectedDeviceUID = device.uniqueID
            self.errorMessage = nil
            self.meter.level = 0
            self.meter.peak = 0
            self.meter.waveform = Array(repeating: 0, count: self.maxBars)
            self.autoPolicy.reset()
            self.willStopRemaining = nil
            // 自动分段会 stop → start 重启，累计段数不能被重置
            if !continuing { self.segmentsSaved = 0 }
            self.nextSegmentIn = 0
            if let autoStop = self.autoStopAfter {
                self.willStopAt = Date().addingTimeInterval(autoStop)
            } else {
                self.willStopAt = nil
            }
            self.startUiTimer()
        }

        // 崩溃/断电恢复标记
        RecoveryCenter.begin(path: cafURL)

        // 录音期间阻止系统休眠
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "正在录音"
        )

        // iOS: 后台录音保活（锁屏/切走也不中断）
        #if os(iOS)
        await MainActor.run {
            var bgTask: UIBackgroundTaskIdentifier = .invalid
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "AudioRecording") {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
            self.backgroundTask = bgTask
        }
        #endif

        // 磁盘空间预警
        if let free = Self.availableDiskSpace(), free < 300 * 1024 * 1024 {
            errorMessage = String(localized: "磁盘剩余空间不足 300MB，长录音可能中断")
        }
    }

    /// 采集是否正在运行（诊断用）
    var isCaptureRunning: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        #if os(iOS)
        if let engine = audioEngine { return engine.isRunning }
        #endif
        return session?.isRunning ?? false
    }

    /// 采集诊断快照（自检 / 问题排查用）
    struct CaptureDiagnostics {
        let running: Bool
        let callbacks: Int
        let secondsSinceLastCapture: Double?
        let level: Float
        let frames: AVAudioFramePosition
        let format: String
    }

    var diagnostics: CaptureDiagnostics {
        stateLock.lock(); defer { stateLock.unlock() }
        let running: Bool
        #if os(iOS)
        running = audioEngine?.isRunning ?? (session?.isRunning ?? false)
        #else
        running = session?.isRunning ?? false
        #endif
        let since = lastCaptureAt > 0 ? Date().timeIntervalSince1970 - lastCaptureAt : nil
        return CaptureDiagnostics(
            running: running,
            callbacks: captureCallbackCount,
            secondsSinceLastCapture: since,
            level: latestLevel,
            frames: audioFileFramePosition,
            format: captureFormatDescription
        )
    }

    /// 录音中打一个标记
    func addMarkerNow() {
        addMarkerNow(group: "")
    }

    /// 录音中打一个标记（可指定分组）
    func addMarkerNow(group: String) {
        guard isRecording else { return }
        let t = clock.elapsed(at: Date().timeIntervalSince1970)
        guard t >= 0 else { return }
        markers.append(t)
        markers.sort()
        markerItems.append(RecordingMarker(time: t, group: group))
        markerItems.sort { $0.time < $1.time }
    }

    /// 撤销最后一个标记（按时间点移除）
    func removeMarker(at time: Double) {
        markers.removeAll { abs($0 - time) < 0.05 }
        markerItems.removeAll { abs($0.time - time) < 0.05 }
    }

    /// 撤销最近一个标记
    func undoLastMarker() {
        guard let last = markerItems.map(\.time).max() else { return }
        removeMarker(at: last)
    }

    // MARK: - 暂停 / 恢复
    func pause() {
        guard isRecording, !isPaused else { return }
        clock.pause(at: Date().timeIntervalSince1970)
        // 倒计时先冻结并隐藏，恢复时按剩余时间重新换算
        if let stopAt = willStopAt {
            willStopRemaining = max(0, stopAt.timeIntervalSinceNow)
            willStopAt = nil
        }
        stateLock.lock(); pausedFlag = true; stateLock.unlock()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            #if os(iOS)
            self.audioEngine?.pause()
            #else
            self.session?.stopRunning()
            #endif
        }
        isPaused = true
    }

    func resume() {
        guard isRecording, isPaused else { return }
        #if os(iOS)
        pausedByInterruption = false
        #endif
        clock.resume(at: Date().timeIntervalSince1970)
        if let remaining = willStopRemaining {
            willStopAt = Date().addingTimeInterval(remaining)
            willStopRemaining = nil
        }
        stateLock.lock(); pausedFlag = false; stateLock.unlock()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(true)
            try? self.audioEngine?.start()
            #else
            self.session?.startRunning()
            #endif
        }
        isPaused = false
    }

    // MARK: - 停止并保存
    func stop() async -> URL? {
        // 无条件落盘：不管状态标记是否正常，只要存在进行中的录音就保存。
        // 同时清空 URL，避免重复调用 stop() 把已经保存过的文件再交出去一次。
        let url = stateLock.withLock {
            recordingFlag = false
            pausedFlag = false
            let pending = recordingURL
            recordingURL = nil
            if pending != nil { stoppingFlag = true }
            return pending
        }
        guard url != nil else { return nil }
        defer { stateLock.withLock { stoppingFlag = false } }

        await MainActor.run {
            self.isRecording = false
            self.isPaused = false
            self.isClipping = false
            self.stopUiTimer()
            self.willStopAt = nil
            self.willStopRemaining = nil
            self.nextSegmentIn = 0
        }

        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
        #if os(iOS)
        await MainActor.run {
            if self.backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(self.backgroundTask)
                self.backgroundTask = .invalid
            }
        }
        #endif

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [weak self] in
                guard let self else { cont.resume(); return }
                #if os(iOS)
                // 先停采集，再释放文件（否则会丢失尾部样本）
                self.stateLock.lock()
                let engine = self.audioEngine
                self.audioEngine = nil
                self.stateLock.unlock()
                if let engine {
                    if self.engineTapInstalled {
                        engine.inputNode.removeTap(onBus: 0)
                    }
                    engine.stop()
                }
                self.engineTapInstalled = false
                #else
                self.session?.stopRunning()
                #endif
                self.captureQueue.sync { }        // 排空进行中的回调，确保写完
                self.stateLock.lock()
                self.audioFile = nil              // 释放即关闭并落盘
                self.session = nil
                self.deviceInput = nil
                self.audioOutput = nil
                self.stateLock.unlock()
                self.reusableBuffer = nil
                self.reusableCapacity = 0
                cont.resume()
            }
        }

        // 文件已关闭落盘，再清除崩溃恢复标记（顺序反了会在关闭窗口期丢失恢复能力）
        RecoveryCenter.finish()

        // iOS: 采集停止后再停用 AudioSession（提前停用会让尾部写入失败）
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        return url
    }

    // MARK: - UI 刷新（30fps，只推轻量数据）
    private func startUiTimer() {
        stopUiTimer()
        let interval: TimeInterval = uiThrottled ? 1.0 : (1.0 / 24.0)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(),
                       repeating: interval,
                       leeway: uiThrottled ? .milliseconds(100) : .milliseconds(15))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        uiTimer = timer
    }

    private func stopUiTimer() {
        uiTimer?.cancel()
        uiTimer = nil
    }

    private func tick() {
        guard isRecording, !isPaused else { return }

        let elapsed = clock.elapsed(at: Date().timeIntervalSince1970)
        let whole = Int(elapsed)

        // 削波提示（所有模式下都更新，成本极低）
        stateLock.lock()
        let clipTime = clippedAt
        stateLock.unlock()
        let clipping = (Date().timeIntervalSince1970 - clipTime) < 0.5
        if isClipping != clipping { isClipping = clipping }

        // 时长只在整秒变化时更新，避免整页重绘（窗口不可见时也要走，保证自动停止/分段正常）
        if whole != lastWholeSecond {
            lastWholeSecond = whole
            durationSeconds = elapsed
        }

        // 窗口不可见时跳过电平与波形发布，但上面的时长与下面的自动判定必须照常执行
        if !uiThrottled {
            stateLock.lock()
            let level = latestLevel
            waveformBuffer.append(level)
            if waveformBuffer.count > maxBars {
                waveformBuffer.removeFirst(waveformBuffer.count - maxBars)
            }
            let snapshot = waveformBuffer
            stateLock.unlock()

            // 高频数据 → 只影响波形/电平两个小视图
            meter.level = level
            if level > meter.peak {
                meter.peak = level
            } else {
                meter.peak = max(0, meter.peak - 0.02)
            }
            if snapshot.count < maxBars {
                meter.waveform = Array(repeating: 0, count: maxBars - snapshot.count) + snapshot
            } else {
                meter.waveform = snapshot
            }
        }

        // MARK: - 自动停止 / 自动分段检查（与界面可见性无关）
        autoPolicy.autoStopAfter = autoStopAfter
        autoPolicy.segmentEvery = segmentEvery
        autoPolicy.segmentBySilence = segmentBySilence
        autoPolicy.silenceDuration = silenceDuration
        nextSegmentIn = autoPolicy.nextSegmentRemaining(elapsed: elapsed)

        stateLock.lock()
        let smoothLevel = silenceEnvelope.value
        stateLock.unlock()

        switch autoPolicy.evaluate(elapsed: elapsed, smoothLevel: smoothLevel) {
        case .stop:
            onAutoStop?()
        case .segment:
            onAutoSegment?()
        case .none:
            break
        }
    }

    enum RecorderError: LocalizedError {
        case permissionDenied
        case cannotAddInput
        case cannotAddOutput
        case cannotAddWriterInput
        case noDevice
        case busy

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return String(localized: "麦克风权限被拒绝，请在「系统设置 › 隐私与安全性 › 麦克风」中允许。")
            case .cannotAddInput: return String(localized: "无法添加音频输入设备。")
            case .cannotAddOutput: return String(localized: "无法添加音频输出。")
            case .cannotAddWriterInput: return String(localized: "无法写入音频文件。")
            case .noDevice: return String(localized: "没有可用的录音设备。")
            case .busy: return String(localized: "上一段录音仍在保存，请稍候再试。")
            }
        }
    }
}

// MARK: - 采样缓冲代理
extension AudioRecorder: AVCaptureAudioDataOutputSampleBufferDelegate {

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        stateLock.lock()
        let recording = recordingFlag
        let paused = pausedFlag
        let currentFile = audioFile
        let currentURL = recordingURL
        stateLock.unlock()

        guard recording, !paused, let currentURL else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        // 1) 电平 + 削波检测（只写两个标量）
        let rms = Self.rms(of: sampleBuffer)
        let peak = Self.peak(of: sampleBuffer)
        let now = Date().timeIntervalSince1970
        stateLock.lock()
        let level = Self.displayLevel(fromRMS: rms)
        latestLevel = level
        // 静音判定用平滑包络，避免底噪抖动反复清零连续静音计时
        let dt = lastEnvelopeAt > 0 ? Float(max(0, now - lastEnvelopeAt)) : 0.02
        _ = silenceEnvelope.update(level, dt: dt)
        lastEnvelopeAt = now
        lastCaptureAt = now
        if peak >= 0.99 { clippedAt = now }
        stateLock.unlock()

        // 2) 写文件
        let file: AVAudioFile
        if let currentFile {
            file = currentFile
        } else if let created = makeFile(for: sampleBuffer, url: currentURL) {
            stateLock.lock()
            audioFile = created
            stateLock.unlock()
            file = created
        } else {
            return
        }

        write(sampleBuffer, to: file)
    }

    /// 用采样块真实格式建文件
    private func makeFile(for sampleBuffer: CMSampleBuffer, url: URL) -> AVAudioFile? {
        guard let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return nil }
        let asbd = asbdPtr.pointee
        let sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48000
        let channels = max(1, Int(asbd.mChannelsPerFrame))

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        do {
            return try AVAudioFile(forWriting: url, settings: settings)
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.errorMessage = String(localized: "无法创建录音文件：\(error.localizedDescription)")
            }
            return nil
        }
    }

    /// CMSampleBuffer → AVAudioPCMBuffer → 文件
    private func write(_ sampleBuffer: CMSampleBuffer, to file: AVAudioFile) {
        guard let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return }
        let asbd = asbdPtr.pointee
        let sourceChannels = max(1, Int(asbd.mChannelsPerFrame))
        let sourceNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return }

        let abl = AudioBufferList.allocate(maximumBuffers: sourceChannels)
        defer { free(abl.unsafeMutablePointer) }

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: abl.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: sourceChannels),
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        let format = file.processingFormat
        let needed = AVAudioFrameCount(frames)

        // 复用缓冲，避免每个音频块重新分配
        let buffer: AVAudioPCMBuffer
        if let cached = reusableBuffer,
           cached.format.channelCount == format.channelCount,
           cached.format.sampleRate == format.sampleRate,
           reusableCapacity >= needed {
            buffer = cached
            buffer.frameLength = needed
        } else {
            guard let fresh = AVAudioPCMBuffer(pcmFormat: format,
                                               frameCapacity: max(needed, 4096)) else { return }
            fresh.frameLength = needed
            reusableBuffer = fresh
            reusableCapacity = fresh.frameCapacity
            buffer = fresh
        }

        let destChannels = Int(format.channelCount)
        guard let dest = buffer.floatChannelData else { return }

        let list = UnsafeMutableAudioBufferListPointer(abl.unsafeMutablePointer)
        let srcCount = list.count

        if sourceNonInterleaved && srcCount >= sourceChannels {
            for ch in 0..<min(sourceChannels, destChannels) {
                guard let src = list[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                dest[ch].update(from: src, count: frames)
            }
        } else if let src = list[0].mData?.assumingMemoryBound(to: Float.self) {
            for ch in 0..<destChannels {
                let dst = dest[ch]
                if destChannels == 1 {
                    if sourceChannels == 1 {
                        dst.update(from: src, count: frames)
                    } else {
                        for i in 0..<frames { dst[i] = src[i * sourceChannels] }
                    }
                } else {
                    let srcCh = min(ch, sourceChannels - 1)
                    for i in 0..<frames { dst[i] = src[i * sourceChannels + srcCh] }
                }
            }
        }

        if enableAGC { applyAGC(to: buffer) }

        // 高通滤波：去掉直流偏移和极低频电流声（<80Hz）
        applyHighpass(to: buffer)

        stateLock.lock()
        let pos = audioFileFramePosition
        stateLock.unlock()

        file.framePosition = pos
        do {
            try file.write(from: buffer)
            stateLock.lock()
            audioFileFramePosition = pos + AVAudioFramePosition(frames)
            stateLock.unlock()
            writeFailures.recordSuccess()
        } catch {
            // 不打断录音，但连续失败必须让用户知道（否则磁盘满时静默丢音频）
            noteWriteFailure(error)
        }

        // 喂给实时字幕引擎
        if let liveTranscriber = liveTranscriber {
            if let speechBuffer = LiveTranscriber.convertToSpeechFormat(buffer) {
                liveTranscriber.feed(buffer: speechBuffer)
            }
        }
    }

    /// 写盘失败处理：连续 3 次（约 60–120ms 音频）即报警一次。
    /// 磁盘满 / 沙盒权限异常时，此前是静默丢弃——用户录完才发现少了内容。
    private func noteWriteFailure(_ error: Error) {
        guard writeFailures.recordFailure() else { return }
        let detail = error.localizedDescription
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.errorMessage = String(
                localized: "录音写入失败，音频可能丢失（\(detail)）。请检查磁盘空间后停止录音并保存。")
        }
    }

    /// 实时自动增益：把电平平滑拉向目标 RMS，限幅防爆音
    private func applyAGC(to buffer: AVAudioPCMBuffer) {
        guard let chans = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        var sum: Float = 0
        for i in 0..<n { let v = chans[0][i]; sum += v * v }
        let rms = sqrtf(sum / Float(n))
        if rms > 0.001 {
            let desired = min(4.0, max(0.25, 0.25 / rms))
            agcGain = agcGain * 0.9 + desired * 0.1
        }
        let g = agcGain
        for ch in 0..<Int(buffer.format.channelCount) {
            let p = chans[ch]
            for i in 0..<n { p[i] = max(-1, min(1, p[i] * g)) }
        }
    }

    /// 一阶高通滤波器：去掉电流声/直流偏移（截止频率 ~60Hz @ 48kHz）
    private func applyHighpass(to buffer: AVAudioPCMBuffer) {
        guard let chans = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        let channels = Int(buffer.format.channelCount)
        let fs = Float(buffer.format.sampleRate > 0 ? buffer.format.sampleRate : 48000)
        highpass.configure(channels: channels, sampleRate: fs)
        for ch in 0..<channels {
            let p = chans[ch]
            for i in 0..<n {
                p[i] = highpass.step(p[i], channel: ch)
            }
        }
    }

    /// 把 RMS 映射成 0…1 的显示电平（对数刻度）。
    ///
    /// 线性 rms*2.2 在正常说话时只有 0.02~0.05，波形看起来像死的一样；
    /// 用 dBFS 刻度（-60…0 dB → 0…1）更接近系统录音机的观感。
    static func displayLevel(fromRMS rms: Float) -> Float {
        guard rms > 0.00005 else { return 0 }          // 低于约 -86 dBFS 视为无声
        let db = 20 * log10f(rms)
        return min(1, max(0, (db + 60) / 60))
    }

    /// RMS（只看第 0 声道，抽样）
    static func rms(of sampleBuffer: CMSampleBuffer) -> Float {
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return 0 }

        let abl = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(abl.unsafeMutablePointer) }

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: abl.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: 1),
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return 0 }

        let list = UnsafeMutableAudioBufferListPointer(abl.unsafeMutablePointer)
        guard let src = list[0].mData?.assumingMemoryBound(to: Float.self) else { return 0 }

        let channels = max(1, Int(list[0].mNumberChannels))
        let total = frames * channels
        guard total > 0 else { return 0 }

        // vDSP 批量计算平方均值（只取第 0 声道）
        let step = max(4, channels)
        let n = total / step
        guard n > 0 else { return 0 }
        var meanSquare: Float = 0
        vDSP_measqv(src, vDSP_Stride(step), &meanSquare, vDSP_Length(n))
        return sqrtf(max(0, meanSquare))
    }

    /// 峰值采样（用于削波检测）
    static func peak(of sampleBuffer: CMSampleBuffer) -> Float {
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return 0 }

        let abl = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(abl.unsafeMutablePointer) }

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: abl.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: 1),
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return 0 }

        let list = UnsafeMutableAudioBufferListPointer(abl.unsafeMutablePointer)
        guard let src = list[0].mData?.assumingMemoryBound(to: Float.self) else { return 0 }

        let channels = max(1, Int(list[0].mNumberChannels))
        let total = frames * channels
        guard total > 0 else { return 0 }

        var peak: Float = 0
        vDSP_maxmgv(src, 1, &peak, vDSP_Length(total))
        return peak
    }
}

#if os(iOS)
// MARK: - iOS 采集：AVAudioEngine + installTap
//
// 真机实测 AVCaptureSession 会出现「startRunning 成功、isRunning 为真，
// 但一次采样回调都不来」的情况（录音文件 0 字节）。AVAudioEngine 的
// installTap 直接挂在输入节点上，是 iOS 上最稳的采集方式。
extension AudioRecorder {

    func startEngineCapture(device: AVCaptureDevice, to url: URL) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: RecorderError.noDevice)
                    return
                }
                do {
                    let audioSession = AVAudioSession.sharedInstance()
                    // 切到用户选中的输入端口（外接 / 蓝牙麦克风）
                    // AVCaptureDevice 的 uniqueID 与 AVAudioSession 的 port.uid 不是同一套标识，
                    // 因此再按名称兜底匹配一次。
                    if let port = audioSession.availableInputs?.first(where: {
                        $0.uid == device.uniqueID || $0.portName == device.localizedName
                    }) {
                        try? audioSession.setPreferredInput(port)
                    }

                    let engine = AVAudioEngine()
                    let inputNode = engine.inputNode
                    let format = inputNode.outputFormat(forBus: 0)
                    guard format.sampleRate > 0, format.channelCount > 0 else {
                        throw RecorderError.noDevice
                    }

                    // 用采集节点的真实格式建文件，避免重采样导致的变调/变速
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVSampleRateKey: format.sampleRate,
                        AVNumberOfChannelsKey: Int(format.channelCount),
                        AVLinearPCMBitDepthKey: 32,
                        AVLinearPCMIsFloatKey: true,
                        AVLinearPCMIsBigEndianKey: false,
                        AVLinearPCMIsNonInterleaved: true
                    ]
                    let file = try AVAudioFile(forWriting: url,
                                               settings: settings,
                                               commonFormat: .pcmFormatFloat32,
                                               interleaved: false)

                    self.stateLock.lock()
                    self.waveformBuffer.removeAll(keepingCapacity: true)
                    self.latestLevel = 0
                    self.silenceEnvelope.reset()
                    self.lastCaptureAt = 0
                    self.lastEnvelopeAt = 0
                    self.agcGain = 1.0
                    self.highpass.reset()
                    self.writeFailures.reset()
                    self.recordingURL = url
                    self.audioFile = file
                    self.audioFileFramePosition = 0
                    self.recordingFlag = true
                    self.pausedFlag = false
                    self.captureCallbackCount = 0
                    self.captureFormatDescription =
                        "\(Int(format.sampleRate))Hz \(format.channelCount)ch \(file.processingFormat.isInterleaved ? "interleaved" : "planar")"
                    self.audioEngine = engine
                    self.stateLock.unlock()

                    inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                        guard let self else { return }
                        // 同步到 captureQueue：串行写文件，且 stop() 能排空未完成的回调
                        self.captureQueue.sync { self.handleEngineBuffer(buffer) }
                    }
                    self.stateLock.lock()
                    self.engineTapInstalled = true
                    self.stateLock.unlock()

                    engine.prepare()
                    try engine.start()
                    cont.resume()
                } catch {
                    // 启动失败：清掉残留状态，避免 isCaptureRunning / diagnostics 读到半初始化的引擎，
                    // 同时删除可能已创建的空 CAF（否则会以 0 字节文件的形式出现在录音库里）
                    self.stateLock.lock()
                    let engine = self.audioEngine
                    let failedURL = self.recordingURL
                    self.audioEngine = nil
                    self.audioFile = nil
                    self.recordingURL = nil
                    self.recordingFlag = false
                    self.stateLock.unlock()
                    if self.engineTapInstalled, let engine {
                        engine.inputNode.removeTap(onBus: 0)
                        engine.stop()
                    }
                    self.engineTapInstalled = false
                    if let failedURL {
                        try? FileManager.default.removeItem(at: failedURL)
                    }
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// AVAudioEngine 输入回调：电平 + 落盘 + 喂实时字幕
    private func handleEngineBuffer(_ incoming: AVAudioPCMBuffer) {
        stateLock.lock()
        captureCallbackCount &+= 1
        lastCaptureAt = Date().timeIntervalSince1970
        let recording = recordingFlag
        let paused = pausedFlag
        let file = audioFile
        stateLock.unlock()

        guard recording, !paused, incoming.frameLength > 0, let file else { return }

        let rms = Self.rms(of: incoming)
        let peak = Self.peak(of: incoming)
        let now = Date().timeIntervalSince1970
        stateLock.lock()
        let level = Self.displayLevel(fromRMS: rms)
        latestLevel = level
        // 静音判定用平滑包络，避免底噪抖动反复清零连续静音计时
        let dt = lastEnvelopeAt > 0 ? Float(max(0, now - lastEnvelopeAt)) : 0.02
        _ = silenceEnvelope.update(level, dt: dt)
        lastEnvelopeAt = now
        lastCaptureAt = now
        if peak >= 0.99 { clippedAt = now }
        stateLock.unlock()

        let buffer: AVAudioPCMBuffer
        if incoming.format == file.processingFormat {
            buffer = incoming
        } else if let converted = Self.convert(incoming, to: file.processingFormat) {
            buffer = converted
        } else {
            return
        }

        if enableAGC { applyAGC(to: buffer) }
        // 高通滤波：去掉直流偏移和极低频电流声
        applyHighpass(to: buffer)

        stateLock.lock()
        let pos = audioFileFramePosition
        stateLock.unlock()

        file.framePosition = pos
        do {
            try file.write(from: buffer)
            stateLock.lock()
            audioFileFramePosition = pos + AVAudioFramePosition(buffer.frameLength)
            stateLock.unlock()
            writeFailures.recordSuccess()
        } catch {
            noteWriteFailure(error)
        }

        if let liveTranscriber, let speechBuffer = LiveTranscriber.convertToSpeechFormat(buffer) {
            liveTranscriber.feed(buffer: speechBuffer)
        }
    }

    /// RMS（只取第 0 声道，抽样计算）
    static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let chans = buffer.floatChannelData else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        let step = max(1, n / 2048)
        var sum: Float = 0
        var i = 0
        while i < n {
            let v = chans[0][i]
            sum += v * v
            i += step
        }
        let count = (n + step - 1) / step
        guard count > 0 else { return 0 }
        return sqrtf(max(0, sum / Float(count)))
    }

    /// 峰值（用于削波检测）
    static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        guard let chans = buffer.floatChannelData else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var peak: Float = 0
        for ch in 0..<Int(buffer.format.channelCount) {
            var p: Float = 0
            vDSP_maxmgv(chans[ch], 1, &p, vDSP_Length(n))
            peak = max(peak, p)
        }
        return peak
    }

    /// PCM 格式转换（仅当文件处理格式与采集格式不一致时用到）
    static func convert(_ input: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let converter = AVAudioConverter(from: input.format, to: format) else { return nil }
        let ratio = format.sampleRate / max(1, input.format.sampleRate)
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var error: NSError?
        var supplied = false
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, out.frameLength > 0 else { return nil }
        return out
    }
}
#endif
