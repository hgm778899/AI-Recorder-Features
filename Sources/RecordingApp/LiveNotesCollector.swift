import Foundation
import SwiftUI

/// 录音中通过语音收集的结构化要点（重点 / 待办 / 结论）。
/// 录音结束或查看纪要时可一键采纳到正式纪要。
@MainActor
final class LiveNotesCollector: ObservableObject {
    struct Note: Identifiable, Equatable {
        enum Kind: String, CaseIterable, Identifiable {
            case keyPoint = "要点"
            case actionItem = "待办"
            case decision = "结论"

            var id: String { rawValue }
            var icon: String {
                switch self {
                case .keyPoint: return "lightbulb.fill"
                case .actionItem: return "checklist"
                case .decision: return "checkmark.seal.fill"
                }
            }
        }

        let id = UUID()
        let kind: Kind
        let text: String
        let time: TimeInterval
    }

    @Published private(set) var notes: [Note] = []

    var isEmpty: Bool { notes.isEmpty }

    func add(kind: Note.Kind, text: String, time: TimeInterval) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // 去重：同类型同内容只留一条
        if notes.contains(where: { $0.kind == kind && $0.text == trimmed }) { return }
        notes.append(Note(kind: kind, text: trimmed, time: time))
    }

    func remove(_ note: Note) {
        notes.removeAll { $0.id == note.id }
    }

    func clear() { notes.removeAll() }

    /// 合并进正式纪要（返回合并后的 summary）
    func merged(into summary: MeetingSummary?) -> MeetingSummary {
        var s = summary ?? MeetingSummary()
        for note in notes {
            switch note.kind {
            case .keyPoint:
                if !s.keyPoints.contains(note.text) { s.keyPoints.append(note.text) }
            case .actionItem:
                if !s.actionItems.contains(where: { $0.text == note.text }) {
                    s.actionItems.append(.init(time: note.time, text: note.text))
                }
            case .decision:
                if !s.decisions.contains(note.text) { s.decisions.append(note.text) }
            }
        }
        return s
    }
}
