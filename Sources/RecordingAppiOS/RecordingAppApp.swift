import SwiftUI
import StoreKit
import Combine

// MARK: - iOS 入口
#if os(iOS)
@main
struct RecordingAppApp: App {
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var store = RecordingStore()
    @StateObject private var systemAudio = SystemAudioRecorder()
    @State private var showSelfTest = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            let args = ProcessInfo.processInfo.arguments
            Group {
                if args.contains("--selftest-record") {
                    RecordSelfTest()
                } else if args.contains("--demo-player") || args.contains("--demo-ai")
                    || args.contains("--demo-details") || args.contains("--demo-tools")
                    || args.contains("--demo-find") || args.contains("--demo-marker")
                    || args.contains("--demo-regex") || args.contains("--demo-fuzzy")
                    || args.contains("--demo-template") || args.contains("--demo-share")
                    || args.contains("--demo-timeline") || args.contains("--demo-select") {
                    PlayerView(recording: DemoData.recording())
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .environmentObject(systemAudio)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-settings") {
                    SettingsView()
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-stats") {
                    DemoStatsView()
                        .environmentObject(store)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-recorder") {
                    RecorderView()
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .environmentObject(systemAudio)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-scenes") {
                    ScenePresetManagerView()
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-teleprompter") {
                    TeleprompterDemo()
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-transcript") {
                    TranscriptPanelDemo()
                } else if args.contains("--demo-rename") || args.contains("--demo-names")
                    || args.contains("--demo-merge") || args.contains("--demo-theme") {
                    DemoListView()
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .environmentObject(systemAudio)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-cluster") {
                    DemoListView()
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .environmentObject(systemAudio)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else if args.contains("--demo-list")
                    || args.contains("--demo-global")
                    || args.contains("--demo-semantic") {
                    DemoListView()
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .environmentObject(systemAudio)
                        .preferredColorScheme(Theme.shared.preferredScheme)
                        .tint(Theme.shared.accent)
                } else {
                    RootView()
                        .environmentObject(recorder)
                        .environmentObject(store)
                        .environmentObject(systemAudio)
                        // 外观由 RootView 内部根据 Theme.preferredScheme 决定（可响应切换）
                        .tint(Theme.shared.accent)
                        .onAppear {
                            AppReviewHelper.onLaunch()
                            // 每周报告：启动刷新内容快照
                            Task { await DigestNotifier.refreshScheduledDigest(store: store) }
                            WatchBridge.shared.activate()
                            WatchBridge.shared.updatePhoneState(
                                isRecording: recorder.isRecording,
                                duration: recorder.durationSeconds
                            )
                            importWatchInbox()
                        }
                        // 输入设备断开：自动保存 + 尝试切换设备续录（iOS 侧与 macOS 对齐）
                        .onChange(of: recorder.inputLostEvent?.id) { _, newID in
                            guard newID != nil, let event = recorder.inputLostEvent else { return }
                            let markers = recorder.markerItems
                            if let url = event.savedURL {
                                store.save(url: url, markers: markers)
                            }
                            recorder.markers = []
                            recorder.markerItems = []
                            recorder.errorMessage = String(
                                localized: "「\(event.lostDeviceName)」已断开，已自动保存")
                            // 尝试回退到任一可用设备续录
                            if let uid = event.fallbackUID,
                               let device = AudioRecorder.discoverDevices().first(where: { $0.uniqueID == uid }) {
                                Task {
                                    try? await recorder.start(device: device, to: makeRecordingURL())
                                }
                            }
                        }
                        .onReceive(NotificationCenter.default.publisher(for: .showRecordSelfTest)) { _ in
                            showSelfTest = true
                        }
                        .sheet(isPresented: $showSelfTest) {
                            RecordSelfTest()
                                .presentationDetents([.medium, .large])
                        }
                        .onOpenURL { url in
                            // 0) 小组件 / 快捷指令
                            if url.scheme == "recordingapp" {
                                switch url.host {
                                case "record":
                                    NotificationCenter.default.post(name: .widgetStartRecording, object: nil)
                                    return
                                case "stop":
                                    NotificationCenter.default.post(name: .widgetStopRecording, object: nil)
                                    return
                                case "open":
                                    NotificationCenter.default.post(name: .widgetOpenRecorder, object: nil)
                                    return
                                default:
                                    break
                                }
                            }
                            // 1) 模板分享链接
                            if TemplateShareImporter.shared.handle(url: url) { return }
                            // 2) 外部音频 / 视频文件（飞书、录音豆、文件 App 等「用其他应用打开」）
                            if url.isFileURL {
                                let scoped = url.startAccessingSecurityScopedResource()
                                Task { @MainActor in
                                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                                    let before = Set(store.recordings.map(\.id))
                                    let n = await store.importMedia(urls: [url])
                                    store.autoTranscribeAfterImport(store.recordings.filter { !before.contains($0.id) })
                                    if n > 0 {
                                        // 导入后自动切到列表页
                                        NotificationCenter.default.post(name: .externalAudioImported, object: n)
                                    }
                                }
                            }
                        }
                }
            }
            .onAppear {
                WidgetStatePublisher.publish(store: store, recorder: recorder)
            }
            .onReceive(NotificationCenter.default.publisher(for: .watchRecordingReceived)) { _ in
                importWatchInbox()
            }
            .onChange(of: recorder.isRecording) { _, recording in
                WidgetStatePublisher.publish(store: store, recorder: recorder)
                WatchBridge.shared.updatePhoneState(isRecording: recording,
                                                    duration: recorder.durationSeconds)
                guard !DemoData.isDemo else { return }
                if recording {
                    LiveActivityManager.shared.start(title: String(localized: "录音"))
                } else {
                    LiveActivityManager.shared.end()
                }
            }
            .onChange(of: store.recordings.count) { _, _ in
                WidgetStatePublisher.publish(store: store, recorder: recorder)
            }
            .onChange(of: scenePhase) { _, _ in
                WidgetStatePublisher.publish(store: store, recorder: recorder)
                WatchBridge.shared.updatePhoneState(isRecording: recorder.isRecording,
                                                    duration: recorder.durationSeconds)
            }
            .onReceive(recorder.$durationSeconds.throttle(for: .seconds(1),
                                                          scheduler: RunLoop.main,
                                                          latest: true)) { d in
                guard !DemoData.isDemo else { return }
                LiveActivityManager.shared.update(duration: d, isPaused: recorder.isPaused)
                WatchBridge.shared.updatePhoneState(isRecording: recorder.isRecording,
                                                    duration: d)
            }
        }
        .onChange(of: store.recordings.count) { _, count in
            if count > 0 { AppReviewHelper.maybeRequest(recordingCount: count) }
        }
    }

    /// 把 WatchInbox 里的手表录音导入录音库；App 不在前台时收到的文件会在下次启动补导
    private func importWatchInbox() {
        let dir = WatchBridge.inboxDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey]
        ) else { return }

        let audioExts = ["m4a", "caf", "wav", "mp3", "aac", "aiff", "aif", "flac", "m4b", "amr"]
        var imported: [RecordingStore.Recording] = []
        for file in files {
            guard audioExts.contains(file.pathExtension.lowercased()) else { continue }
            let sidecar = file.deletingPathExtension().appendingPathExtension("json")
            let meta = (try? Data(contentsOf: sidecar)).flatMap {
                try? JSONDecoder().decode(WatchFileMeta.self, from: $0)
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
            let createdAt = meta?.createdAt ?? (attrs?[.creationDate] as? Date) ?? Date()
            let title = meta?.title ?? String(localized: "手表录音")
            let group = String(localized: "手表")
            let markers = (meta?.markers ?? []).map {
                RecordingMarker(time: $0.time, name: $0.name, group: group, colorIndex: 4)
            }

            if let recording = store.saveWatchRecording(url: file,
                                                        title: title,
                                                        createdAt: createdAt,
                                                        duration: meta?.duration ?? 0,
                                                        markers: markers) {
                imported.append(recording)
                try? FileManager.default.removeItem(at: sidecar)
            }
        }

        if !imported.isEmpty {
            // 复用主 App 的「录完自动转写」开关
            store.autoTranscribeAfterImport(imported)
        }
    }
}
#endif
