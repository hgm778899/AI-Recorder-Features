import SwiftUI
import StoreKit

// MARK: - iOS 入口
#if os(iOS)
@main
struct RecordingAppApp: App {
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var store = RecordingStore()
    @StateObject private var systemAudio = SystemAudioRecorder()
    @State private var showSelfTest = false

    var body: some Scene {
        WindowGroup {
            let args = ProcessInfo.processInfo.arguments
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
                    .onAppear { AppReviewHelper.onLaunch() }
                    .onReceive(NotificationCenter.default.publisher(for: .showRecordSelfTest)) { _ in
                        showSelfTest = true
                    }
                    .sheet(isPresented: $showSelfTest) {
                        RecordSelfTest()
                            .presentationDetents([.medium, .large])
                    }
                    .onOpenURL { url in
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
        .onChange(of: store.recordings.count) { _, count in
            if count > 0 { AppReviewHelper.maybeRequest(recordingCount: count) }
        }
    }
}
#endif
