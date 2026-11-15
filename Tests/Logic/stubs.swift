import Foundation
import SwiftUI

// ── 基础类型 stub ──
struct TranscriptSegment: Codable, Equatable, Identifiable {
    var id: String { "\(time)" }
    let time: Double
    var text: String
    var speaker: String? = nil
}

func formatDuration(_ t: Double) -> String {
    let total = Int(t.rounded())
    return String(format: "%02d:%02d", total / 60, total % 60)
}

enum DocumentExporter {
    static func exportPDF(title: String, lines: [String], to url: URL) throws {
        try (lines.joined(separator: "\n") + "\n" + title)
            .write(to: url, atomically: true, encoding: .utf8)
    }
}

final class Theme {
    static let shared = Theme()
    var accentName = "pink"
    static func paletteRGB(for name: String) -> (r: Double, g: Double, b: Double) {
        (1.0, 0.34, 0.60)
    }
}

// GlobalSearch 只取 Group/Result 形状（与真实实现一致）
enum GlobalSearch {
    struct Result: Identifiable, Equatable {
        let id = UUID()
        let recordingID: UUID
        let recordingTitle: String
        let segmentID: String?
        let time: Double
        let snippet: String
        var context: String
        var score: Double = 1
        var semanticScore: Double = 0
    }
    struct Group: Identifiable, Equatable {
        let recordingID: UUID
        let recordingTitle: String
        var results: [Result]
        var createdAt = Date()
        var id: UUID { recordingID }
        var hitCount: Int { results.count }
    }
    static func totalHits(_ g: [Group]) -> Int { g.reduce(0) { $0 + $1.results.count } }
}

// RecordingStore 只取 Recording 形状
enum RecordingStore {
    struct Recording: Identifiable {
        let id = UUID()
        var title: String
        var transcript: String?
        var segments: [TranscriptSegment] = []
        var duration: Double = 0
        var createdAt = Date()
        var url = URL(fileURLWithPath: "/tmp/none.m4a")
        var byteSize: Int64 = 1_000_000
        var pinned = false
        var mood: String? = nil
        var tags: [String] = []
        var notes: String? = nil
        var sizeText: String { ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file) }
        var baseName: String { url.deletingPathExtension().lastPathComponent }
        var fileName: String { url.lastPathComponent }
    }
}
