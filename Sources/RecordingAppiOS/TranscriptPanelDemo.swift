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
        .preferredColorScheme(Theme.shared.isLight ? .light : .dark)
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
            VStack(spacing: 10) {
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
                .foregroundStyle(isActive ? theme.accent : Theme.shadeBase.opacity(0.9))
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
                    Text(seg.speaker ?? "未标注")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(theme.accent.opacity(0.16), in: Capsule())
                    Button {
                        editingSegmentID = isEditing ? nil : seg.id
                    } label: {
                        Image(systemName: isEditing ? "checkmark" : "pencil")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(isEditing ? theme.accent : Theme.surface(0.35))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isActive ? theme.accent.opacity(0.08) : .clear)
    }

    private var activeID: String? {
        var found: TranscriptSegment?
        for seg in segments where seg.time <= currentTime + 0.05 { found = seg }
        return found?.id
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
