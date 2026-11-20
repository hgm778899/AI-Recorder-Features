#if os(macOS)
import SwiftUI

/// Mac 录音工作区右栏：录音时实时显示转写，停止后回到检查器。
struct MacLiveTranscriptSidebar: View {
    @EnvironmentObject private var recorder: AudioRecorder
    @EnvironmentObject private var store: RecordingStore
    let liveTranscriber: LiveTranscriber
    /// 录音中命中的关键词（用于高亮提示）
    let lastKeywordHit: String?

    @ObservedObject private var theme = Theme.shared
    @State private var translateTarget: String?

    /// 已定稿 + 正在识别的文本，按句切分后逐行展示
    private var lines: [(text: String, isPartial: Bool)] {
        var result: [(String, Bool)] = []
        let finals = liveTranscriber.finalText
            .split(whereSeparator: { $0 == "\n" || $0 == "。" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for line in finals { result.append((line, false)) }

        let partial = liveTranscriber.partialText.trimmingCharacters(in: .whitespaces)
        if !partial.isEmpty { result.append((partial, true)) }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.cardBorder)

            transcriptScroll

            Divider().overlay(Theme.cardBorder)
            footer
        }
        .frame(width: 300)
        .frame(maxHeight: .infinity)
        .background(Theme.surface(0.02))
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(recorder.isPaused ? Color.orange : Color.red.opacity(0.9))
                .frame(width: 5, height: 5)
            Text("实时转写")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text(0.6))
            Spacer(minLength: 4)
            Menu {
                Button("关闭翻译") { translateTarget = nil }
                Button("English") { translateTarget = "en" }
                Button("日本語") { translateTarget = "ja" }
                Button("한국어") { translateTarget = "ko" }
            } label: {
                Image(systemName: translateTarget == nil ? "globe" : "character.bubble.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(translateTarget == nil ? Theme.text(0.35) : theme.accent)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    // MARK: - 正文

    private var transcriptScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if lines.isEmpty {
                        VStack(spacing: 7) {
                            Image(systemName: "waveform")
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(Theme.text(0.28))
                            Text(liveTranscriber.isActive ? "等待语音输入…" : "未开启实时字幕")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.text(0.35))
                            if !liveTranscriber.isActive {
                                Text("点下方「字幕」开启")
                                    .font(.system(size: 9))
                                    .foregroundStyle(Theme.text(0.25))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    }

                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line.text)
                            .font(.system(size: 12))
                            .foregroundStyle(line.isPartial ? Theme.text(0.45) : Theme.text(0.85))
                            .italic(line.isPartial)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.isPartial ? "partial" : "final")
                    }

                    if let hit = lastKeywordHit {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 8))
                            Text("已标记：\(hit)")
                                .font(.system(size: 9, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(theme.accent.opacity(0.1), in: Capsule())
                    }

                    if let target = translateTarget {
                        if #available(macOS 15.0, *) {
                            TranslatedCaption(source: liveTranscriber.finalText, targetCode: target)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: liveTranscriber.finalText) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("partial", anchor: .bottom)
                }
            }
            .onChange(of: liveTranscriber.partialText) { _, _ in
                proxy.scrollTo("partial", anchor: .bottom)
            }
        }
    }

    // MARK: - 底部

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("\(lines.filter { !$0.isPartial }.count) 句")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.3))
                Spacer(minLength: 4)
                Text(formatDuration(recorder.durationSeconds))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text(0.3))
            }
            Text("录音结束后会自动写入转写")
                .font(.system(size: 8))
                .foregroundStyle(Theme.text(0.22))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
#endif
