import SwiftUI

/// 转写面板预览（--demo-transcript）：直接渲染带说话人的转写面板，
/// 用于验证内联编辑 / 重听定位 / 播放高亮，无需滚动到底部。
struct TranscriptPanelDemo: View {
    @StateObject private var recorder = AudioRecorder()
    @StateObject private var store = RecordingStore()

    var body: some View {
        ZStack {
            AuroraBackground()
            TranscriptDemoScroll()
                .environmentObject(recorder)
                .environmentObject(store)
        }
        .preferredColorScheme(Theme.shared.preferredScheme)
        .tint(Theme.shared.accent)
    }
}

/// 把 PlayerView 的转写面板逻辑复制到独立视图，便于单独预览
struct TranscriptDemoScroll: View {
    @State private var segments: [TranscriptSegment] = DemoData.recording().segments
    @State private var editingSegmentID: String?
    @FocusState private var focusedSegmentID: String?
    @State private var currentTime: TimeInterval = 0
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("产品评审会议记录")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Theme.text())
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("05:12")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.35))
                    }
                    Text("\(segments.count) 句 · \(speakerNames.count) 位说话人 · 已转写")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.42))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)

                Text("转写文本")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 0) {
                    ForEach(segments) { seg in
                        row(seg)
                        if seg.id != segments.last?.id {
                            Divider().overlay(Theme.surface(0.05))
                        }
                    }
                }
                .padding(.vertical, 4)
                .glass(radius: 16, highlight: 0.6, shadowOpacity: 0.2)
            }
            .padding(20)
        }
    }

    private func row(_ seg: TranscriptSegment) -> some View {
        let isActive = activeID == seg.id
        let isEditing = editingSegmentID == seg.id
        return HStack(alignment: .top, spacing: 8) {
            Button {
                currentTime = seg.time
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "play.fill").font(.system(size: 7, weight: .bold))
                    Text(formatDuration(seg.time))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(isActive ? theme.accent : Theme.text(0.42))
                .frame(width: 56, alignment: .leading)
                .padding(.top, 1)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                if isEditing {
                    TextField("", text: Binding(
                        get: { seg.text },
                        set: { nv in
                            guard let i = segments.firstIndex(where: { $0.id == seg.id }) else { return }
                            segments[i].text = nv
                        }
                    ), axis: .vertical)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.9))
                    .textFieldStyle(.plain)
                    .lineLimit(1...8)
                    .padding(6)
                    .background(theme.accent.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.35), lineWidth: 1))
                } else {
                    Text(seg.text)
                        .font(.system(size: 12))
                        .foregroundStyle(isActive ? Theme.text() : Theme.text(0.85))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(speakerTint(seg.speaker ?? ""))
                            .frame(width: 4, height: 4)
                        Text(seg.speaker ?? "未标注")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.text(0.68))
                    }
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.surface(0.06), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                    Button {
                        editingSegmentID = isEditing ? nil : seg.id
                    } label: {
                        Image(systemName: isEditing ? "checkmark" : "pencil")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(isEditing ? theme.accent : Theme.surface(0.35))
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button {
                            mergeNext(seg)
                        } label: {
                            Label(String(localized: "与下一段合并"), systemImage: "arrow.down.merge")
                        }
                        Button {
                            splitSeg(seg)
                        } label: {
                            Label(String(localized: "按标点拆分"), systemImage: "scissors")
                        }
                        Divider()
                        Button(role: .destructive) {
                            if let i = segments.firstIndex(where: { $0.id == seg.id }) {
                                segments.remove(at: i)
                            }
                        } label: {
                            Label(String(localized: "删除这一段"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.surface(0.35))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isActive ? theme.accent.opacity(0.06) : .clear)
    }

    private var speakerNames: [String] {
        var seen: [String] = []
        for seg in segments {
            if let name = seg.speaker, !name.isEmpty, !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    private func speakerTint(_ name: String) -> Color {
        let idx = speakerNames.firstIndex(of: name) ?? 0
        return MarkerPalette.color(at: idx % MarkerPalette.names.count)
    }

    private var activeID: String? {
        var found: TranscriptSegment?
        for seg in segments where seg.time <= currentTime + 0.05 { found = seg }
        return found?.id
    }

    private func mergeNext(_ seg: TranscriptSegment) {
        guard let i = segments.firstIndex(where: { $0.id == seg.id }), i + 1 < segments.count else { return }
        let next = segments[i + 1]
        segments[i] = TranscriptSegment(time: seg.time,
                                       text: seg.text + " " + next.text,
                                       speaker: seg.speaker)
        segments.remove(at: i + 1)
    }

    private func splitSeg(_ seg: TranscriptSegment) {
        guard let i = segments.firstIndex(where: { $0.id == seg.id }) else { return }
        let parts = PlayerView.splitByPunctuation(seg.text)
        guard parts.count > 1 else { return }
        var newSegs: [TranscriptSegment] = []
        var offset = 0
        for part in parts {
            let t = seg.time + Double(offset) * 0.25
            newSegs.append(TranscriptSegment(time: t, text: part, speaker: seg.speaker))
            offset += part.count
        }
        segments.replaceSubrange(i...i, with: newSegs)
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
