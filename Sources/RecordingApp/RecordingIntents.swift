import AppIntents
import Foundation
import AVFoundation

/// 开始录音
struct StartRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "开始录音"
    static var description = IntentDescription("用默认输入设备开始一段新录音")

    func perform() async throws -> some IntentResult {
        let recorder: AudioRecorder = await MainActor.run { AppServices.recorder }
        let selectedUID: String = await MainActor.run { recorder.selectedDeviceUID }
        let devices = AudioRecorder.discoverDevices()
        let device = devices.first(where: { $0.uniqueID == selectedUID }) ?? devices.first
        guard let device else {
            throw NSError(domain: "RecordingIntents", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "没有可用的录音设备")])
        }
        do {
            try await recorder.start(device: device, to: makeRecordingURL())
        } catch {
            throw NSError(domain: "RecordingIntents", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])
        }
        return .result()
    }
}

/// 停止并保存
struct StopRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "停止录音"
    static var description = IntentDescription("停止当前录音并保存到录音列表")

    func perform() async throws -> some IntentResult {
        let recorder: AudioRecorder = await MainActor.run { AppServices.recorder }
        let markers: [RecordingMarker] = await MainActor.run { recorder.markerItems }
        let url = await recorder.stop()
        if let url {
            await MainActor.run {
                _ = AppServices.store.save(url: url, markers: markers)
            }
        }
        return .result()
    }
}

/// 暂停 / 继续
struct PauseResumeIntent: AppIntent {
    static var title: LocalizedStringResource = "暂停或继续录音"
    static var description = IntentDescription("暂停或继续当前录音")

    func perform() async throws -> some IntentResult {
        let recorder: AudioRecorder = await MainActor.run { AppServices.recorder }
        await MainActor.run {
            if recorder.isRecording {
                if recorder.isPaused { recorder.resume() } else { recorder.pause() }
            }
        }
        return .result()
    }
}

/// 快捷指令集合
struct RecordingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRecordingIntent(),
            phrases: [
                "\(.applicationName) 开始录音",
                "用 \(.applicationName) 开始录音",
                "\(.applicationName) 开始录制"
            ],
            shortTitle: "开始录音",
            systemImageName: "record.circle"
        )
        AppShortcut(
            intent: StopRecordingIntent(),
            phrases: [
                "\(.applicationName) 停止录音",
                "\(.applicationName) 结束录音"
            ],
            shortTitle: "停止录音",
            systemImageName: "stop.circle"
        )
        AppShortcut(
            intent: PauseResumeIntent(),
            phrases: [
                "\(.applicationName) 暂停录音",
                "\(.applicationName) 继续录音"
            ],
            shortTitle: "暂停/继续",
            systemImageName: "pause.circle"
        )
    }
}
