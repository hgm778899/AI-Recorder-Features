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

final class Theme {
    static let shared = Theme()
    var accentName = "pink"
    static func paletteRGB(for name: String) -> (r: Double, g: Double, b: Double) {
        (1.0, 0.34, 0.60)
    }
    // ShareCardView 用到的形状/颜色成员（颜色在测试里不需要真实渲染值）
    static func text(_ opacity: Double = 1) -> Color { .black }
    static var card: Color { .white }
    static var cardBorder: Color { .gray }
    static var hairline: Color { .gray }
    static let cardRadius: CGFloat = 10
    static func surface(_ opacity: Double) -> Color { .black.opacity(opacity) }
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
final class RecordingStore {
    /// 录音列表（与真实类型同形：实例属性）
    var recordings: [Recording] = []

    // importMinute 依赖的方法签名（测试只覆盖 parseSegments 纯函数，不做网络流程）
    func importMedia(urls: [URL]) async -> Int { 0 }
    func setTranscript(_ text: String, segments: [TranscriptSegment] = [], for recording: Recording) {}
    func autoTranscribeAfterImport(_ items: [Recording]) {}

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

// SemanticSearch stub：用固定映射产出确定性向量，便于测试聚类逻辑
// 映射规则：文本含 "A" → [1,0,0]；含 "B" → [0,1,0]；含 "C" → [0,0,1]；
//          含 "DIM3" → [1,1,1,1]（维度不同，用于验证越界防护）；其他 → nil
enum SemanticSearch {
    static var vectors: [String: [Double]] = [:]

    static func setVector(_ text: String, _ v: [Double]) {
        vectors[text] = v
    }
    static func reset() { vectors.removeAll() }

    static func embedding(for text: String) -> [Double]? {
        if let v = vectors[text] { return v }
        if text.contains("DIM3") { return [1, 1, 1, 1] }
        if text.contains("A") { return [1, 0, 0] }
        if text.contains("B") { return [0, 1, 0] }
        if text.contains("C") { return [0, 0, 1] }
        if text.contains("SAME") { return [1, 1, 0] }
        return nil
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, a.count > 0 else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        guard na > 0, nb > 0 else { return 0 }
        return dot / (na.squareRoot() * nb.squareRoot())
    }

    static var isAvailable: Bool { !vectors.isEmpty }

    /// 与真实实现同形：返回 (候选下标, 相关度) 列表
    static func rank(query: String, candidates: [String]) -> [(index: Int, score: Double)] {
        guard let qv = embedding(for: query) else { return [] }
        var out: [(index: Int, score: Double)] = []
        for (i, c) in candidates.enumerated() {
            if let cv = embedding(for: c) {
                out.append((index: i, score: cosine(qv, cv)))
            }
        }
        return out
    }
}

// Keychain stub：测试环境无 Keychain 需求，内存字典即可
enum Keychain {
    private static var store: [String: String] = [:]
    static func save(_ key: String, value: String) { store[key] = value }
    static func read(_ key: String) -> String? { store[key] }
    static func delete(_ key: String) { store.removeValue(forKey: key) }
}

// RecordingMarker 最小形状（FeishuAPI 会议纪要导出用；与真实类型同形）
struct RecordingMarker: Codable, Equatable, Hashable {
    var time: Double
    var name: String = ""
    var group: String = ""
    var colorIndex: Int = -1

    var id: String { "\(time)-\(name)-\(group)" }
}

// waveColor stub（WaveformBars 用；测试不渲染颜色值）
func waveColor(t: Double) -> Color { .blue }

// LLMSettings / LLMClient / FoundationModelsBridge stub：
// TranscriptProofreader.correct 在测试中走「未配置」路径返回原文
@MainActor
final class LLMSettings: ObservableObject {
    static let shared = LLMSettings()
    var isConfigured: Bool { false }
}

@MainActor
enum LLMClient {
    struct Message {
        enum Role { case user, assistant }
        let role: Role
        let content: String
    }
    static func chat(system: String, user: String, followOutputLanguage: Bool = true) async throws -> String { "" }
    static func chat(system: String, messages: [Message]) async throws -> String { "" }
}

enum FoundationModelsBridge {
    static var isModelAvailable: Bool { false }
}
