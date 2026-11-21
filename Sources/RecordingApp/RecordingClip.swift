import Foundation

/// 从 A-B 选区收藏下来的音频片段。
/// 只存时间区间与名称，真正导出时再裁剪音频。
struct RecordingClip: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var start: Double
    var end: Double
    var createdAt: Date = Date()

    var duration: Double { max(0, end - start) }
}
