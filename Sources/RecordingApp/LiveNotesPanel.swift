import SwiftUI

/// 录音中语音收集的要点 / 待办 / 结论面板
struct LiveNotesPanel: View {
    @ObservedObject var collector: LiveNotesCollector
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text("语音记录")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.7))
                Spacer()
                Text("\(collector.notes.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text(0.4))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Theme.surface(0.08), in: Capsule())
            }

            ForEach(collector.notes.suffix(4)) { note in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: note.kind.icon)
                        .font(.system(size: 9))
                        .foregroundStyle(theme.accent.opacity(0.85))
                        .frame(width: 12)
                    Text(note.text)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.8))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Button {
                        collector.remove(note)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.surface(0.3))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if collector.notes.count > 4 {
                Text("还有 \(collector.notes.count - 4) 条…")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.35))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glass(radius: 14)
    }
}
