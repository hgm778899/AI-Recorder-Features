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
    @Published var selectedDeviceUID: String = ""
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

    private var audioFile: AVAudioFile?
    private var audioFileFramePosition: AVAudioFramePosition = 0
    private var recordingURL: URL?

    private var recordingFlag = false
    private var pausedFlag = false
    private var latestLevel: Float = 0
    private var clippedAt: TimeInterval = 0
    private var agcGain: Float = 1.0
    private var waveformBuffer: [Float] = []
    private let maxBars = 72

    private var startTime: TimeInterval = 0
    private var lastWholeSecond: Int = -1
    private var uiTimer: DispatchSourceTimer?

    /// 窗口不可见/最小时置为 true：只保留 1Hz 时长刷新，彻底停掉电平重绘
    private(set) var uiThrottled = false

    func setUIThrottled(_ value: Bool) {
        guard uiThrottled != value else { return }
        uiThrottled = value
        if isRecording { startUiTimer() }
    }

    /// 复用写入缓冲，避免每个音频块都重新分配
    private var reusableBuffer: AVAudioPCMBuffer?
    private var reusableCapacity: AVAudioFrameCount = 0
    private var activityToken: NSObjectProtocol?
    #if os(iOS)
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    #endif
    private var disconnectObserver: Any?
    /// 高通滤波器状态（去除电流声/直流偏移）
    private var hpPrevIn: Float = 0
    private var hpPrevOut: Float = 0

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

    private var currentSegmentStart: TimeInterval = 0
    private var silenceStartTime: TimeInterval?
    private var autoStopping = false

    /// 自动分段触发回调（RecorderView 中处理停止→保存→重启）
    var onAutoSegment: (() -> Void)?
    /// 自动停止触发回调
    var onAutoStop: (() -> Void)?

    override init() {
        meter = MeterModel(barCount: 72)
        super.init()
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
    }

    deinit {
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
    func start(device: AVCaptureDevice, to url: URL) async throws {
        guard !isRecording else { return }
        guard await requestPermission() else { throw RecorderError.permissionDenied }

        // iOS: 配置 AVAudioSession（降噪/回声消除/低延迟）
        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playAndRecord, mode: .default,
                                      options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers])
        try? audioSession.setPreferredIOBufferDuration(0.005)
        try? audioSession.setActive(true)
        #endif

        let cafURL = url.deletingPathExtension().appendingPathExtension("caf")

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    cont.resume(throwing: RecorderError.noDevice)
                    return
                }
                do {
                    let session = AVCaptureSession()
                    #if os(iOS)
                    session.sessionPreset = .high
                    #endif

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

        await MainActor.run {
            self.isRecording = true
            self.isPaused = false
            self.durationSeconds = 0
            self.markers = []
            self.markerItems = []
            self.isClipping = false
            self.lastWholeSecond = -1
            self.startTime = Date().timeIntervalSince1970
            self.activeDeviceName = device.localizedName
            self.selectedDeviceUID = device.uniqueID
            self.errorMessage = nil
            self.meter.level = 0
            self.meter.peak = 0
            self.meter.waveform = Array(repeating: 0, count: self.maxBars)
            self.currentSegmentStart = 0
            self.silenceStartTime = nil
            self.autoStopping = false
            self.segmentsSaved = 0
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
        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "AudioRecording") {
            UIApplication.shared.endBackgroundTask(bgTask)
        }
        self.backgroundTask = bgTask
        #endif

        // 磁盘空间预警
        if let free = Self.availableDiskSpace(), free < 300 * 1024 * 1024 {
            errorMessage = String(localized: "磁盘剩余空间不足 300MB，长录音可能中断")
        }
    }

    /// 录音中打一个标记
    func addMarkerNow() {
        addMarkerNow(group: "")
    }

    /// 录音中打一个标记（可指定分组）
    func addMarkerNow(group: String) {
        guard isRecording else { return }
        let t = Date().timeIntervalSince1970 - startTime
        guard t >= 0 else { return }
        markers.append(t)
        markers.sort()
        markerItems.append(RecordingMarker(time: t, group: group))
        markerItems.sort { $0.time < $1.time }
    }

    // MARK: - 暂停 / 恢复
    func pause() {
        guard isRecording, !isPaused else { return }
        stateLock.lock(); pausedFlag = true; stateLock.unlock()
        sessionQueue.async { [weak self] in self?.session?.stopRunning() }
        isPaused = true
    }

    func resume() {
        guard isRecording, isPaused else { return }
        stateLock.lock(); pausedFlag = false; stateLock.unlock()
        sessionQueue.async { [weak self] in self?.session?.startRunning() }
        isPaused = false
    }

    // MARK: - 停止并保存
    func stop() async -> URL? {
        // 无条件落盘：不管状态标记是否正常，只要存在进行中的录音就保存
        let url = stateLock.withLock {
            recordingFlag = false
            pausedFlag = false
            return recordingURL
        }
        guard url != nil else { return nil }

        await MainActor.run {
            self.isRecording = false
            self.isPaused = false
            self.isClipping = false
            self.stopUiTimer()
        }
        RecoveryCenter.finish()

        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
        #if os(iOS)
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        #endif

        // iOS: 停用 AudioSession
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [weak self] in
                guard let self else { cont.resume(); return }
                self.session?.stopRunning()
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

        let elapsed = Date().timeIntervalSince1970 - startTime
        let whole = Int(elapsed)

        // 削波提示（所有模式下都更新，成本极低）
        stateLock.lock()
        let clipTime = clippedAt
        stateLock.unlock()
        let clipping = (Date().timeIntervalSince1970 - clipTime) < 0.5
        if isClipping != clipping { isClipping = clipping }

        // 窗口不可见时只更新时长，完全跳过电平与波形发布
        if uiThrottled {
            if whole != lastWholeSecond {
                lastWholeSecond = whole
                durationSeconds = elapsed
            }
            return
        }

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

        // 时长只在整秒变化时更新，避免整页重绘
        if whole != lastWholeSecond {
            lastWholeSecond = whole
            durationSeconds = elapsed
        }

        // MARK: - 自动停止 / 自动分段检查
        guard !autoStopping else { return }

        // 自动停止
        if let autoStop = autoStopAfter, elapsed >= autoStop {
            autoStopping = true
            onAutoStop?()
            return
        }

        // 自动分段（按固定时长）
        if let segment = segmentEvery {
            let segElapsed = elapsed - currentSegmentStart
            nextSegmentIn = max(0, segment - segElapsed)
            if segElapsed >= segment {
                autoStopping = true
                onAutoSegment?()
                return
            }
        } else {
            nextSegmentIn = 0
        }

        // 自动分段（按静音）
        if segmentBySilence {
            let silenceThreshold: Float = 0.02  // RMS 低于此值视为静音
            if level < silenceThreshold {
                if silenceStartTime == nil {
                    silenceStartTime = elapsed
                } else if let ss = silenceStartTime, elapsed - ss >= silenceDuration {
                    autoStopping = true
                    onAutoSegment?()
                    return
                }
            } else {
                silenceStartTime = nil
            }
        }
    }

    enum RecorderError: LocalizedError {
        case permissionDenied
        case cannotAddInput
        case cannotAddOutput
        case cannotAddWriterInput
        case noDevice

        var errorDescription: String? {
            switch self {
            case .permissionDenied: return String(localized: "麦克风权限被拒绝，请在「系统设置 › 隐私与安全性 › 麦克风」中允许。")
            case .cannotAddInput: return String(localized: "无法添加音频输入设备。")
            case .cannotAddOutput: return String(localized: "无法添加音频输出。")
            case .cannotAddWriterInput: return String(localized: "无法写入音频文件。")
            case .noDevice: return String(localized: "没有可用的录音设备。")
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
        stateLock.lock()
        latestLevel = min(1.0, rms * 2.2)
        if peak >= 0.99 { clippedAt = Date().timeIntervalSince1970 }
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
        } catch {
            // 写失败不打断录音
        }

        // 喂给实时字幕引擎
        if let liveTranscriber = liveTranscriber {
            if let speechBuffer = LiveTranscriber.convertToSpeechFormat(buffer) {
                liveTranscriber.feed(buffer: speechBuffer)
            }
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
        // RC=1/(2πf_c) → α≈0.992 (48kHz, 60Hz)；宽频按典型设备自适应
        let fs = Float(buffer.format.sampleRate > 0 ? buffer.format.sampleRate : 48000)
        let fc: Float = 60
        let rc: Float = 1.0 / (2.0 * .pi * fc)
        let dt: Float = 1.0 / fs
        let alpha: Float = rc / (rc + dt)
        for ch in 0..<Int(buffer.format.channelCount) {
            let p = chans[ch]
            for i in 0..<n {
                let x = p[i]
                let y = alpha * (hpPrevOut + x - hpPrevIn)
                hpPrevIn = x; hpPrevOut = y
                p[i] = max(-1, min(1, y))
            }
        }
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
