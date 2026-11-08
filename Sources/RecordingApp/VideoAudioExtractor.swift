import Foundation
import AVFoundation

/// 视频转文字前置：从视频提取音轨为 M4A。
enum VideoAudioExtractor {
    static let videoExts = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv"]

    static func isVideo(_ url: URL) -> Bool {
        videoExts.contains(url.pathExtension.lowercased())
    }

    static func extract(url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw NSError(domain: "VideoAudio", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "视频没有音轨")])
        }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: out)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "VideoAudio", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "无法创建导出会话")])
        }
        if #available(macOS 15.0, iOS 18.0, *) {
            try await session.export(to: out, as: .m4a)
        } else {
            session.outputURL = out
            session.outputFileType = .m4a
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { c.resume() }
            }
            guard session.status == .completed else {
                throw NSError(domain: "VideoAudio", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "音轨提取失败")])
            }
        }
        return out
    }
}
