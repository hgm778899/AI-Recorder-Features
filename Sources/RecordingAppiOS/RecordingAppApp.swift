import SwiftUI
import StoreKit

// MARK: - iOS 入口
#if os(iOS)
@main
struct RecordingAppApp: App {
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var store = RecordingStore()
    @StateObject private var systemAudio = SystemAudioRecorder()

    var body: some Scene {
        WindowGroup {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--demo-player") || args.contains("--demo-ai")
                || args.contains("--demo-details") || args.contains("--demo-tools")
                || args.contains("--demo-find") || args.contains("--demo-marker")
                || args.contains("--demo-regex") || args.contains("--demo-fuzzy")
                || args.contains("--demo-template") || args.contains("--demo-share")
                || args.contains("--demo-timeline") || args.contains("--demo-select") {
                PlayerView(recording: DemoData.recording())
                    .environmentObject(recorder)
                    .environmentObject(store)
                    .environmentObject(systemAudio)
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
            } else if args.contains("--demo-settings") {
                SettingsView()
                    .environmentObject(recorder)
                    .environmentObject(store)
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
            } else if args.contains("--demo-teleprompter") {
                TeleprompterDemo()
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
            } else if args.contains("--demo-transcript") {
                TranscriptPanelDemo()
            } else if args.contains("--demo-rename") || args.contains("--demo-names")
                || args.contains("--demo-merge") || args.contains("--demo-theme") {
                DemoListView()
                    .environmentObject(recorder)
                    .environmentObject(store)
                    .environmentObject(systemAudio)
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
            } else if args.contains("--demo-cluster") {
                DemoListView()
                    .environmentObject(recorder)
                    .environmentObject(store)
                    .environmentObject(systemAudio)
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
            } else if args.contains("--demo-list") {                DemoListView()
                    .environmentObject(recorder)
                    .environmentObject(store)
                    .environmentObject(systemAudio)
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
            } else {
                RootView()
                    .environmentObject(recorder)
                    .environmentObject(store)
                    .environmentObject(systemAudio)
                    .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
                    .tint(Theme.shared.accent)
                    .onAppear { AppReviewHelper.onLaunch() }
                    .onOpenURL { url in
                        // 模板分享链接导入
                        TemplateShareImporter.shared.handle(url: url)
                    }
            }
        }
        .onChange(of: store.recordings.count) { _, count in
            if count > 0 { AppReviewHelper.maybeRequest(recordingCount: count) }
        }
    }
}
#endif
