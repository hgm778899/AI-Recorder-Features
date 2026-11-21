#if os(macOS)
import SwiftUI
import Foundation

/// 录音工作区右侧检查器：本次状态、最近录音、存储、快捷键。
struct MacRecorderInspector: View {
    @EnvironmentObject private var recorder: AudioRecorder
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var theme = Theme.shared
    @State private var inputDeviceCount = -1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                section("本次录音") {
                    row("状态", statusText)
                    row("时长", formatDuration(recorder.durationSeconds), mono: true)
                    row("标记", "\(recorder.markerItems.count)", mono: true)
                }

                section("输入设备") {
                    HStack(spacing: 6) {
                        Image(systemName: "mic")
                            .font(.system(size: 9, weight: .medium))
                        Text(inputName)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(Theme.text(0.7))

                    if inputDeviceCount == 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9, weight: .semibold))
                            Text("未发现输入设备")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.orange)
                        Text("连接麦克风后可在这里查看电平")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.3))
                    } else if recorder.isRecording {
                        LevelMeterView(meter: recorder.meter, isRecording: true)
                    } else if !recorder.isClipping {
                        Text("在顶部「输入设备」菜单切换")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.3))
                        Text("录音时显示输入电平和削波提示")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.3))
                    }

                    if recorder.isClipping {
                        ClippingBadge(compact: true)
                    }
                }

                section("最近录音") {
                    if store.recordings.isEmpty {
                        Text("还没有录音")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.38))
                    } else {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(store.recordings.prefix(5)) { rec in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(rec.title)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Theme.text(0.78))
                                            .lineLimit(1)
                                        Text(rec.createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(Theme.text(0.32))
                                    }
                                    Spacer(minLength: 4)
                                    Text(formatDuration(rec.duration))
                                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.text(0.35))
                                }
                            }
                        }
                    }

                    Button {
                        NotificationCenter.default.post(name: .macShowLibrary, object: nil)
                    } label: {
                        HStack(spacing: 3) {
                            Text("全部录音")
                            Image(systemName: "arrow.right")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }

                section("存储") {
                    HStack(spacing: 4) {
                        Image(systemName: store.isInICloudDrive ? "icloud.fill" : "internaldrive")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(store.isInICloudDrive
                                             ? theme.accent
                                             : Theme.text(0.35))
                        Text(store.isInICloudDrive
                             ? "iCloud Drive"
                             : LocalizedStringKey("仅本机"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.text(0.68))
                        Spacer(minLength: 4)
                    }
                    row("占用", byteText, mono: true)
                    row("文件", "\(store.recordings.count)", mono: true)
                }

                section("快捷键") {
                    keyRow("开始 / 停止", "⌥⌘R")
                    keyRow("打标记", "⌘M")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 20)
        }
        .task {
            inputDeviceCount = AudioRecorder.discoverDevices().count
        }
    }

    private var statusText: String {
        if recorder.isRecording {
            return recorder.isPaused ? String(localized: "已暂停") : String(localized: "录音中")
        }
        return String(localized: "待机")
    }

    private var inputName: String {
        let name = recorder.activeDeviceName
        return name.isEmpty ? String(localized: "未选择输入设备") : name
    }

    private var byteText: String {
        let total = store.recordings.reduce(Int64(0)) { $0 + $1.byteSize }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.text(0.35))
            content()
        }
    }

    private func row(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(LocalizedStringKey(label))
                .font(.system(size: 10))
                .foregroundStyle(Theme.text(0.35))
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10,
                              weight: .medium,
                              design: mono ? .monospaced : .default))
                .monospacedDigit()
                .foregroundStyle(Theme.text(0.7))
                .lineLimit(1)
        }
    }

    private func keyRow(_ label: String, _ key: String) -> some View {
        HStack(spacing: 8) {
            Text(LocalizedStringKey(label))
                .font(.system(size: 10))
                .foregroundStyle(Theme.text(0.35))
            Spacer(minLength: 4)
            Text(key)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.55))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
        }
    }
}
#endif
