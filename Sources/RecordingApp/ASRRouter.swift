import Foundation
import Network

/// 转写引擎统一路由：Apple 本地 / 讯飞方言 / 自建服务器 / 端侧离线。
/// Apple 引擎返回带时间戳段落（由各调用方单独处理）；其余引擎返回整段文本。
@MainActor
enum ASRRouter {
    private static let monitor = NWPathMonitor()
    private static var monitorStarted = false

    /// 推测当前离线（用于云端引擎转写前警告）
    static var isProbablyOffline: Bool {
        if !monitorStarted {
            monitor.pathUpdateHandler = { _ in } // 仅激活可达性检测
            monitor.start(queue: .global())
            monitorStarted = true
        }
        let path = monitor.currentPath
        guard let interface = path.availableInterfaces.first else { return true }
        return path.status != .satisfied || interface.type == .other
    }
    /// 当前是否选择了已就绪的非 Apple 引擎。
    static var useNonApple: Bool {
        switch TranscriptionPrefs.engine {
        case "xfyun": return XFYunASR.shared.isConfigured
        case "custom": return CustomASR.shared.isConfigured
        case "local": return LocalASR.shared.isReady
        default: return false
        }
    }

    static var busyLabel: String {
        switch TranscriptionPrefs.engine {
        case "xfyun": return String(localized: "讯飞方言识别中…")
        case "custom": return String(localized: "自建服务器识别中…")
        case "local": return String(localized: "端侧离线识别中…")
        default: return String(localized: "正在本地识别…")
        }
    }

    /// 非 Apple 引擎整段转写。
    static func transcribe(url: URL) async throws -> String {
        switch TranscriptionPrefs.engine {
        case "xfyun": return try await XFYunASR.shared.transcribe(url: url)
        case "custom": return try await CustomASR.shared.transcribe(url: url)
        case "local": return try await LocalASR.shared.transcribe(url: url)
        default:
            throw NSError(domain: "ASR", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "未选择可用的转写引擎")])
        }
    }
}