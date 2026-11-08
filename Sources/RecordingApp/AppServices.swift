import Foundation

/// 全局共享服务：App 主进程与 App Intents（Siri / 快捷指令）共用同一实例，
/// 保证快捷指令操作的就是当前录音引擎与录音库。
enum AppServices {
    @MainActor static let recorder = AudioRecorder()
    @MainActor static let store = RecordingStore()
    @MainActor static let systemAudio = SystemAudioRecorder()
}
