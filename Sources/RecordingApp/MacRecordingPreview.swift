#if os(macOS)
import SwiftUI

/// Mac 录音列表第三栏：选中录音的波形 + 转写预览 + 标记。
struct MacRecordingPreview: View {
    let recording: RecordingStore.Recording
    let waveform: [Float]?
    let onOpen: () -> Void
    /// 在新窗口打开（多窗口对照）
    var onOpenInNewWindow: (() -> Void)? = nil
    let onExportAudio: () -> Void
    let onRevealInFinder: () -> Void
    let onDelete: () -> Void

    @ObservedObject private var theme = Theme.shared
    @State private var pane: Pane = .overview

    private enum Pane: String, CaseIterable, Identifiable {
        case overview, transcript, details
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return String(localized: "概览")
            case .transcript: return String(localized: "转写")
            case .details: return String(localized: "详情")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.cardBorder)

            panePicker

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch pane {
                    case .overview:
                        waveformBlock
                        transcriptBlock()
                    case .transcript:
                        transcriptBlock(full: true)
                    case .details:
                        metaBlock
                        if !recording.markers.isEmpty { markerBlock }
                    }
                }
                .padding(20)
            }

            Divider().overlay(Theme.cardBorder)
            actions
        }
        .background(Theme.pageBackground)
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(recording.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text())
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 5) {
                Text(formatDuration(recording.duration))
                Text("·")
                Text(recording.sizeText)
                Text("·")
                Text(recording.createdAt.formatted(.dateTime.year().month().day().hour().minute()))
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(Theme.text(0.4))
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var panePicker: some View {
        HStack(spacing: 2) {
            ForEach(Pane.allCases) { item in
                let on = pane == item
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { pane = item }
                } label: {
                    Text(LocalizedStringKey(item.title))
                        .font(.system(size: 10, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? theme.accent : Theme.text(0.45))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(on ? theme.accent.opacity(0.12) : .clear,
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.surface(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    // MARK: - 波形

    private var waveformBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("波形")
            if let bars = waveform, !bars.isEmpty {
                PreviewWaveform(bars: bars)
                    .frame(height: 64)
                    .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 6) {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                    Text("波形生成中")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.text(0.3))
                        .lineLimit(1)
                }
                .frame(height: 64)
            }
        }
    }

    // MARK: - 元信息

    private var metaBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("信息")
            row("时长", formatDuration(recording.duration), mono: true)
            row("大小", recording.sizeText, mono: true)
            row("创建", recording.createdAt.formatted(.dateTime.year().month().day().hour().minute()), mono: true)
            if let mood = recording.mood, !mood.isEmpty {
                row("情绪", mood)
            }
            if !recording.tags.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("标签")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.35))
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        ForEach(recording.tags.prefix(4), id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Theme.text(0.6))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Theme.surface(0.06), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    // MARK: - 标记

    private var markerBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionLabel("标记")
            ForEach(recording.markers.prefix(8), id: \.time) { marker in
                HStack(spacing: 6) {
                    Text(formatDuration(marker.time))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text(0.35))
                    Text(marker.name.isEmpty ? marker.group : marker.name)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.65))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 转写预览

    private func transcriptBlock(full: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                sectionLabel("转写预览")
                Spacer(minLength: 4)
                if let t = recording.transcript, !t.isEmpty {
                    Text("\(t.count) 字")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text(0.28))
                }
            }

            if let text = recording.transcript, !text.isEmpty {
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.62))
                    .lineSpacing(3)
                    .lineLimit(full ? nil : 14)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                Text("还没有转写")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
            }
        }
    }

    // MARK: - 底部操作

    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("打开")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)

            if let onOpenInNewWindow {
                iconButton("macwindow.badge.plus", help: "在新窗口打开", action: onOpenInNewWindow)
            }
            iconButton("square.and.arrow.up", help: "导出音频", action: onExportAudio)
            iconButton("folder", help: "在访达中显示", action: onRevealInFinder)
            Spacer(minLength: 0)
            iconButton("trash", help: "移到回收站", action: onDelete)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func iconButton(_ icon: String, help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.text(0.5))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.surface(0.05)))
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(LocalizedStringKey(title))
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Theme.text(0.32))
    }

    private func row(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(LocalizedStringKey(label))
                .font(.system(size: 10))
                .foregroundStyle(Theme.text(0.35))
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10, weight: .medium,
                              design: mono ? .monospaced : .default))
                .monospacedDigit()
                .foregroundStyle(Theme.text(0.68))
                .lineLimit(1)
        }
    }
}
/// 预览用波形：自适应宽度，最多 96 根
private struct PreviewWaveform: View {
    let bars: [Float]

    private var values: [Float] {
        let target = 96
        guard bars.count > target else { return bars }
        let step = Double(bars.count) / Double(target)
        return (0..<target).map { i in
            let start = min(bars.count - 1, Int(Double(i) * step))
            let end = min(bars.count, max(start + 1, Int(Double(i + 1) * step)))
            let slice = bars[start..<end]
            return slice.reduce(0, +) / Float(slice.count)
        }
    }

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let count = values.count
            let slot = size.width / CGFloat(count)
            let width = max(1.2, slot * 0.55)
            for (i, v) in values.enumerated() {
                let level = Double(min(1, max(0, v)))
                let h = max(2.0, CGFloat(level) * size.height)
                let x = CGFloat(i) * slot + (slot - width) / 2
                let rect = CGRect(x: x, y: (size.height - h) / 2, width: width, height: h)
                context.fill(
                    RoundedRectangle(cornerRadius: width / 2).path(in: rect),
                    with: .color(Theme.text(0.26 + 0.22 * level))
                )
            }
        }
    }
}
#endif
