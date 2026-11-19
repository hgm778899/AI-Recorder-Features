#if os(watchOS)
import AVFoundation
import Foundation
import WatchKit

/// 手表本地录音：AVAudioRecorder + 实时电平，停止后写入 WatchRecordingStore。
@MainActor
final class WatchRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = WatchRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var levels: [Float] = Array(repeating: 0.1, count: 22)
    @Published private(set) var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var startedAt: Date?
    private var timer: Timer?
    private var outputURL: URL?

    func start() {
        guard !isRecording else { return }
        errorMessage = nil

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
        } catch {
            errorMessage = String(localized: "麦克风不可用")
            return
        }

        let folder = WatchRecordingStore.shared.folder
        let url = folder.appendingPathComponent("watch-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.delegate = self
            guard rec.record() else {
                errorMessage = String(localized: "录音失败")
                return
            }
            recorder = rec
            outputURL = url
            startedAt = Date()
            elapsed = 0
            isRecording = true
            startTimer()
            WKInterfaceDevice.current().play(.start)
        } catch {
            errorMessage = String(localized: "录音失败")
        }
    }

    func stop() {
        guard isRecording else { return }
        let duration = max(0, Date().timeIntervalSince(startedAt ?? Date()))
        let url = outputURL
        recorder?.stop()
        recorder = nil
        outputURL = nil
        startedAt = nil
        isRecording = false
        stopTimer()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        WKInterfaceDevice.current().play(.stop)

        if let url, FileManager.default.fileExists(atPath: url.path) {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            guard duration >= 0.5, size > 1024 else {
                try? FileManager.default.removeItem(at: url)
                errorMessage = String(localized: "录音失败")
                return
            }
            WatchRecordingStore.shared.add(url: url, duration: duration)
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let recorder, isRecording else { return }
        elapsed = max(0, Date().timeIntervalSince(startedAt ?? Date()))
        recorder.updateMeters()
        let db = recorder.averagePower(forChannel: 0)
        let level = max(0, min(1, (db + 52) / 52))
        levels.removeFirst()
        levels.append(level)
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            if self.isRecording { self.stop() }
        }
    }
}
#endif
