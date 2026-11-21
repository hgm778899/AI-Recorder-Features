import SwiftUI
import AVFoundation

/// 输入设备选择器：自动列出所有可用音频输入（含蓝牙设备）
struct DeviceSelector: View {
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var systemAudio: SystemAudioRecorder

    @State private var devices: [AVCaptureDevice] = []

    var body: some View {
        Menu {
            ForEach(devices, id: \.uniqueID) { device in
                Button {
                    select(device)
                } label: {
                    if device.uniqueID == recorder.selectedDeviceUID {
                        Label(device.localizedName, systemImage: "checkmark")
                    } else {
                        Text(device.localizedName)
                    }
                }
                .disabled(recorder.isRecording)
            }
            if devices.isEmpty {
                Text("未发现录音设备")
            }
            Divider()
            Button("刷新设备列表") { loadDevices() }
                .disabled(recorder.isRecording)
            Divider()
            Button("录制系统声音（会议/网课）") { startSystemAudio() }
                .disabled(recorder.isRecording || systemAudio.isRecording)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "hifispeaker.and.waveform")
                    .font(.system(size: 12, weight: .medium))
                Text(recorder.activeDeviceName.isEmpty ? String(localized: "选择输入设备") : recorder.activeDeviceName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.text(0.5))
            }
            .foregroundStyle(Theme.text(0.9))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(.white)
        .fixedSize()
        // 背景放在 Menu 外层，否则会被 borderlessButton 样式丢掉
        .glassCapsule()
        // .task 随视图消失自动取消，不会像 Timer 那样泄漏
        .task {
            loadDevices()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                if !recorder.isRecording {
                    loadDevices()
                }
            }
        }
    }

    private func loadDevices() {
        let found = AudioRecorder.discoverDevices()
        devices = found
        guard !found.isEmpty else { return }

        // 上次选择的设备还在：同步显示名（设备可能被重命名）
        if let current = found.first(where: { $0.uniqueID == recorder.selectedDeviceUID }) {
            if recorder.activeDeviceName != current.localizedName {
                recorder.activeDeviceName = current.localizedName
            }
            return
        }

        // 首次启动，或原设备已断开：回退到默认/首选设备
        let preferred = found.first {
            $0.localizedName.contains("麦克风")
                || $0.localizedName.lowercased().contains("microphone")
        }
        if let pick = preferred ?? found.first {
            recorder.selectedDeviceUID = pick.uniqueID
            recorder.activeDeviceName = pick.localizedName
        }
    }

    private func startSystemAudio() {
        Task {
            do {
                try await systemAudio.start(to: makeRecordingURL())
            } catch {
                systemAudio.errorMessage = error.localizedDescription
            }
        }
    }

    private func select(_ device: AVCaptureDevice) {
        recorder.selectedDeviceUID = device.uniqueID
        recorder.activeDeviceName = device.localizedName
    }
}
