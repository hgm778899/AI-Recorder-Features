import SwiftUI

/// 字幕导出格式
enum SubtitleFormat: String, CaseIterable, Identifiable {
    case srt
    case vtt
    case groupedText

    var id: String { rawValue }

    var ext: String {
        switch self {
        case .srt: return "srt"
        case .vtt: return "vtt"
        case .groupedText: return "txt"
        }
    }

    var label: String {
        switch self {
        case .srt: return String(localized: "SRT 字幕")
        case .vtt: return String(localized: "VTT 网页字幕")
        case .groupedText: return String(localized: "按说话人分组文本")
        }
    }

    var icon: String {
        switch self {
        case .srt: return "captions.bubble"
        case .vtt: return "globe"
        case .groupedText: return "person.2.text.rectangle"
        }
    }

    var hint: String {
        switch self {
        case .srt: return String(localized: "通用字幕格式，带时间轴")
        case .vtt: return String(localized: "HTML5 播放器可直接加载")
        case .groupedText: return String(localized: "按说话人分段，适合会议记录")
        }
    }
}

/// 字幕格式选择弹窗
struct SubtitleFormatSheet: View {
    let recording: RecordingStore.Recording
    let onPick: (SubtitleFormat) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("导出字幕")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text())
                Text(recording.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.45))
                    .lineLimit(1)
            }

            VStack(spacing: 8) {
                ForEach(SubtitleFormat.allCases) { fmt in
                    Button {
                        onPick(fmt)
                        dismiss()
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: fmt.icon)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(theme.accent)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(theme.accent.opacity(0.12)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fmt.label)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.text(0.9))
                                Text(fmt.hint)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.text(0.42))
                            }
                            Spacer()
                            Text(".\(fmt.ext)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.text(0.35))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                                .fill(Theme.surface(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Button("取消") { dismiss() }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text(0.55))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 380)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .background(Theme.pageBackground)
    }
}
