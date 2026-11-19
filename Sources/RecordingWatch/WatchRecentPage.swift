#if os(watchOS)
import AVFoundation
import SwiftUI
import WatchKit

struct WatchRecentPage: View {
    @ObservedObject private var store = WatchRecordingStore.shared
    @ObservedObject private var session = WatchSession.shared

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text("最近")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WatchTheme.text(0.55))
                    Spacer(minLength: 2)
                    if store.pendingCount > 0 {
                        Button {
                            session.syncPending()
                            WKInterfaceDevice.current().play(.click)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(WatchTheme.text(0.4))
                        }
                        .buttonStyle(.plain)
                    }
                    Text("\(store.recordings.count)")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(WatchTheme.text(0.32))
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)

                if store.recordings.isEmpty {
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(WatchTheme.text(0.45))
                        Text("没有录音")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(WatchTheme.text(0.6))
                        Text("回到录音页开始")
                            .font(.system(size: 9))
                            .foregroundStyle(WatchTheme.text(0.35))
                    }
                    .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                } else {
                    List {
                        ForEach(store.recordings) { recording in
                            NavigationLink(value: recording) {
                                WatchRecordingRow(recording: recording)
                            }
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    store.delete(recording)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.carousel)
                }
            }
            .navigationDestination(for: WatchRecording.self) { recording in
                WatchRecordingDetail(recording: recording)
            }
        }
    }
}

struct WatchRecordingRow: View {
    let recording: WatchRecording

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(recording.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(recording.dateText)
                    Text(recording.durationText)
                        .monospacedDigit()
                    if !recording.markerList.isEmpty {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 7, weight: .medium))
                        Text("\(recording.markerList.count)")
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(WatchTheme.text(0.4))
            }
            Spacer(minLength: 4)
            Image(systemName: recording.synced ? "checkmark.circle" : "arrow.up.circle")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(recording.synced
                                 ? WatchTheme.text(0.3)
                                 : WatchTheme.accent.opacity(0.8))
        }
        .padding(.vertical, 2)
    }
}

struct WatchRecordingDetail: View {
    let recording: WatchRecording
    @ObservedObject private var store = WatchRecordingStore.shared
    @ObservedObject private var player = WatchPlayer.shared
    @Environment(\.dismiss) private var dismiss

    private var current: WatchRecording {
        store.recordings.first(where: { $0.id == recording.id }) ?? recording
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 7) {
                Text(current.title)
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(current.dateTimeText)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(WatchTheme.text(0.4))

                Button {
                    player.toggle(current)
                } label: {
                    Image(systemName: player.playingID == current.id
                          ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 40, weight: .regular))
                        .foregroundStyle(WatchTheme.accent)
                }
                .buttonStyle(.plain)

                Text(current.durationText)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .monospacedDigit()

                if !current.markerList.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("标记")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(WatchTheme.text(0.35))
                        ForEach(current.markerList) { marker in
                            Button {
                                player.play(current, at: marker.time)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(WatchFormat.duration(marker.time))
                                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(WatchTheme.text(0.35))
                                    Text(marker.name)
                                        .font(.system(size: 9))
                                        .foregroundStyle(WatchTheme.text(0.65))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 1)
                }

                HStack(spacing: 3) {
                    Image(systemName: current.synced ? "checkmark.circle" : "arrow.up.circle")
                        .font(.system(size: 9, weight: .medium))
                    Text(current.synced ? "已同步到 iPhone" : "待同步")
                        .font(.system(size: 9))
                }
                .foregroundStyle(WatchTheme.text(0.42))

                Button(role: .destructive) {
                    player.stop()
                    store.delete(current)
                    dismiss()
                } label: {
                    Label("删除", systemImage: "trash")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
        }
        .onDisappear { player.stop() }
    }
}

@MainActor
final class WatchPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = WatchPlayer()
    @Published private(set) var playingID: UUID?

    private var player: AVAudioPlayer?

    func toggle(_ recording: WatchRecording) {
        if playingID == recording.id {
            stop()
            return
        }
        stop()

        let url = WatchRecordingStore.shared.url(for: recording)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.play()
            player = p
            playingID = recording.id
        } catch {
            playingID = nil
        }
    }

    /// 从标记位置开始播放
    func play(_ recording: WatchRecording, at time: TimeInterval) {
        if playingID != recording.id {
            toggle(recording)
        }
        guard let player else { return }
        player.currentTime = min(max(0, time), max(0, player.duration - 0.1))
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}
#endif
