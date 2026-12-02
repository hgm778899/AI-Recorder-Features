import Foundation
import AVFoundation
import SwiftUI

#if os(macOS)
import ScreenCaptureKit
import CoreMedia

/// 独立的音频落盘器：在采集队列上直接写，不经过主线程
private final class SystemAudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var position: AVAudioFramePosition = 0
    private var reusable: AVAudioPCMBuffer?
    private var capacity: AVAudioFrameCount = 0
    private var url: URL?
    /// 写盘失败报警状态机（与 AudioRecorder 同款：静默丢数据不可接受）
    private var writeFailures = WriteFailureTracker()
    /// 连续写失败时回调（由 recorder 转到 UI 层）
    var onWriteFailure: ((String) -> Void)?

    func open(_ target: URL) {
        lock.lock()
        url = target
        file = nil
        position = 0
        reusable = nil
        capacity = 0
        writeFailures.reset()
        lock.unlock()
    }

    func close() -> URL? {
        lock.lock()
        let u = url
        file = nil
        reusable = nil
        lock.unlock()
        return u
    }

    func write(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return }

        lock.lock()
        let existing = file
        let targetURL = url
        lock.unlock()
        guard let targetURL else { return }

        let target: AVAudioFile
        if let existing {
            target = existing
        } else if let created = makeFile(for: sampleBuffer, url: targetURL) {
            lock.lock(); file = created; lock.unlock()
            target = created
        } else {
            return
        }

        guard let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return }
        let asbd = asbdPtr.pointee
        let sourceChannels = max(1, Int(asbd.mChannelsPerFrame))
        let sourceNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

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

        let format = target.processingFormat
        let needed = AVAudioFrameCount(frames)
        let buffer: AVAudioPCMBuffer
        if let cached = reusable,
           cached.format.channelCount == format.channelCount,
           cached.format.sampleRate == format.sampleRate,
           capacity >= needed {
            buffer = cached
            buffer.frameLength = needed
        } else if let fresh = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(needed, 8192)) {
            fresh.frameLength = needed
            reusable = fresh
            capacity = fresh.frameCapacity
            buffer = fresh
        } else {
            return
        }

        let destChannels = Int(format.channelCount)
        guard let dest = buffer.floatChannelData else { return }
        let list = UnsafeMutableAudioBufferListPointer(abl.unsafeMutablePointer)

        if sourceNonInterleaved && list.count >= sourceChannels {
            for ch in 0..<min(sourceChannels, destChannels) {
                guard let src = list[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                dest[ch].update(from: src, count: frames)
            }
        } else if let src = list[0].mData?.assumingMemoryBound(to: Float.self) {
            for ch in 0..<destChannels {
                let dst = dest[ch]
                let srcCh = min(ch, sourceChannels - 1)
                if destChannels == 1 && sourceChannels == 1 {
                    dst.update(from: src, count: frames)
                } else {
                    for i in 0..<frames { dst[i] = src[i * sourceChannels + srcCh] }
                }
            }
        }

        lock.lock()
        let pos = position
        lock.unlock()

        target.framePosition = pos
        do {
            try target.write(from: buffer)
            lock.lock()
            position = pos + AVAudioFramePosition(frames)
            writeFailures.recordSuccess()
            lock.unlock()
        } catch {
            // 不打断录制，但连续失败必须让用户知道（磁盘满时此前完全静默）
            lock.lock()
            let shouldReport = writeFailures.recordFailure()
            lock.unlock()
            if shouldReport {
                let detail = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    self?.onWriteFailure?(detail)
                }
            }
        }
    }

    private func makeFile(for sampleBuffer: CMSampleBuffer, url: URL) -> AVAudioFile? {
        guard let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return nil }
        let asbd = asbdPtr.pointee
        let sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 48000
        let channels = max(1, Int(asbd.mChannelsPerFrame))

        return try? AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
    }
}

/// 系统声音录制（ScreenCaptureKit 音频专录），适合录会议 / 网课里对方的声音
@MainActor
final class SystemAudioRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var durationSeconds: Double = 0
    @Published var errorMessage: String?

    private var stream: SCStream?
    private let captureQueue = DispatchQueue(label: "app.systemaudio", qos: .userInitiated)
    private let sink = SystemAudioSink()

    private var startedAt: Date?
    private var timer: DispatchSourceTimer?

    enum SysAudioError: LocalizedError {
        case noDisplay
        case startFailed(String)

        var errorDescription: String? {
            switch self {
            case .noDisplay: return String(localized: "无法获取可录制的显示器")
            case .startFailed(let m): return String(localized: "系统声音录制启动失败：\(m)")
            }
        }
    }

    func start(to url: URL) async throws {
        guard !isRecording else { return }
        errorMessage = nil

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw SysAudioError.startFailed(error.localizedDescription + "（请到「系统设置 › 隐私与安全性 › 屏幕录制」允许本应用）")
        }

        guard let display = content.displays.first else { throw SysAudioError.noDisplay }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 6

        let cafURL = url.deletingPathExtension().appendingPathExtension("caf")
        try? FileManager.default.removeItem(at: cafURL)
        sink.onWriteFailure = { [weak self] detail in
            self?.errorMessage = String(
                localized: "系统声音写入失败，部分音频可能丢失（\(detail)）。请检查磁盘空间。")
        }
        sink.open(cafURL)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: captureQueue)
        try await stream.startCapture()

        self.stream = stream
        isRecording = true
        durationSeconds = 0
        startedAt = Date()
        startTimer()
        RecoveryCenter.begin(path: cafURL)
    }

    func stop() async -> URL? {
        guard isRecording else { return nil }
        isRecording = false
        stopTimer()

        if let stream { try? await stream.stopCapture() }
        stream = nil

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            captureQueue.async { cont.resume() }
        }

        let url = sink.close()
        RecoveryCenter.finish()
        return url
    }

    private func startTimer() {
        stopTimer()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: 0.5, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            guard let self, let startedAt = self.startedAt else { return }
            self.durationSeconds = Date().timeIntervalSince(startedAt)
        }
        t.resume()
        timer = t
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }
}

extension SystemAudioRecorder: SCStreamOutput, SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream,
                            didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                            of type: SCStreamOutputType) {
        guard type == .audio else { return }
        // 直接在采集队列落盘，保证顺序
        sink.write(sampleBuffer)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.errorMessage = message
            self.isRecording = false
            self.stopTimer()
        }
    }
}

#else

/// iOS 占位实现
@MainActor
final class SystemAudioRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var durationSeconds: Double = 0
    @Published var errorMessage: String?

    func start(to url: URL) async throws {
        errorMessage = String(localized: "iOS 录制系统声音：打开「控制中心」→ 长按录屏按钮 → 开启「麦克风」→ 开始录制。录音将保存到相册，可导入 App 转写。")
    }

    func stop() async -> URL? { nil }
}

#endif
