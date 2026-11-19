#if os(watchOS)
import SwiftUI

struct WatchRecordPage: View {
    @ObservedObject private var recorder = WatchRecorder.shared
    @ObservedObject private var store = WatchRecordingStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("录音")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WatchTheme.text(0.55))
                Spacer(minLength: 4)
                syncBadge
            }

            Spacer(minLength: 4)

            Text(WatchFormat.duration(recorder.elapsed))
                .font(.system(size: 38, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(WatchTheme.text())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.12), value: Int(recorder.elapsed))

            LevelBars(levels: recorder.levels, active: recorder.isRecording)
                .frame(height: 22)
                .padding(.top, 6)

            Spacer(minLength: 5)

            HStack(spacing: 12) {
                if recorder.isRecording {
                    roundButton(icon: recorder.isPaused ? "play.fill" : "pause.fill") {
                        if recorder.isPaused {
                            recorder.resume()
                        } else {
                            recorder.pause()
                        }
                    }
                } else {
                    Color.clear.frame(width: 34, height: 34)
                }

                Button {
                    if recorder.isRecording {
                        recorder.stop()
                    } else {
                        recorder.start()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(recorder.isRecording
                                  ? Color.red.opacity(0.9)
                                  : WatchTheme.accent)
                            .frame(width: 58, height: 58)
                        if recorder.isRecording {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(.white)
                                .frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)

                if recorder.isRecording {
                    roundButton(icon: "bookmark.fill",
                                disabled: recorder.isPaused,
                                accent: true) {
                        recorder.addMarker()
                    }
                } else {
                    Color.clear.frame(width: 34, height: 34)
                }
            }

            Text(statusText)
                .font(.system(size: 10))
                .foregroundStyle(WatchTheme.text(0.45))
                .padding(.top, 5)
                .lineLimit(1)

            if let error = recorder.errorMessage {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }

            Spacer(minLength: 2)

            HStack(spacing: 4) {
                Text("\(store.recordings.count) 条")
                Spacer(minLength: 2)
                if store.pendingCount > 0 {
                    Text("\(store.pendingCount) 待同步")
                }
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(WatchTheme.text(0.32))
        }
        .padding(.horizontal, 9)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private var syncBadge: some View {
        if store.pendingCount > 0 {
            HStack(spacing: 2) {
                Image(systemName: "arrow.up.circle")
                    .font(.system(size: 9, weight: .medium))
                Text("\(store.pendingCount)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
            }
            .foregroundStyle(WatchTheme.text(0.45))
        } else if !store.recordings.isEmpty {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(WatchTheme.text(0.3))
        }
    }

    private var statusText: String {
        if recorder.isPaused { return String(localized: "已暂停") }
        if recorder.isRecording {
            if recorder.markers.isEmpty { return String(localized: "正在录音") }
            return String(localized: "正在录音 · \(recorder.markers.count) 标记")
        }
        if let latest = store.recordings.first {
            return latest.synced
                ? String(localized: "已同步到 iPhone")
                : String(localized: "已保存 · 待同步")
        }
        return String(localized: "点按开始")
    }

    private func roundButton(icon: String,
                             disabled: Bool = false,
                             accent: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent
                                 ? WatchTheme.accent.opacity(disabled ? 0.3 : 0.9)
                                 : WatchTheme.text(disabled ? 0.25 : 0.65))
                .frame(width: 34, height: 34)
                .background(Circle().fill(WatchTheme.text(0.07)))
                .overlay(Circle().strokeBorder(WatchTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

struct LevelBars: View {
    let levels: [Float]
    let active: Bool

    var body: some View {
        Group {
            if active {
                HStack(spacing: 2) {
                    ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(WatchTheme.accent.opacity(0.85))
                            .frame(width: 2.5, height: max(2, CGFloat(level) * 22))
                    }
                }
                .animation(.easeOut(duration: 0.1), value: levels)
            } else {
                Rectangle()
                    .fill(WatchTheme.text(0.12))
                    .frame(height: 1)
                    .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
#endif
