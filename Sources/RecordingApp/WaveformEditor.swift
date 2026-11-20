import SwiftUI
import AVFoundation

// MARK: - 高分辨率波形分析器（编辑器用）

@MainActor
final class WaveformEditorModel: ObservableObject {
    @Published var bars: [Float] = []
    @Published var isAnalyzing = false
    @Published var zoomLevel: Double = 1.0

    private var baseBarCount = 200
    private var rawPeaks: [Float] = []

    func analyze(url: URL) {
        bars = []
        isAnalyzing = true
        rawPeaks = []

        let targetCount = baseBarCount * 4

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let file = try AVAudioFile(forReading: url)
                let totalFrames = UInt32(file.length)
                if totalFrames == 0 {
                    Task { @MainActor in
                        self.isAnalyzing = false
                        self.rawPeaks = Array(repeating: 0.15, count: targetCount)
                        self.recomputeBars()
                    }
                    return
                }

                // 流式分块统计峰值，避免整文件载入内存
                let rawPeaks = streamPeakBars(file: file, barCount: targetCount, decimate: 4)

                let peaks: [Float]
                let peakMax = rawPeaks.max() ?? 0
                if peakMax > 0.0005 {
                    let scale = min(8.0, 0.95 / peakMax)
                    peaks = rawPeaks.map { min(1.0, max(0.05, $0 * scale)) }
                } else {
                    peaks = Array(repeating: 0.05, count: targetCount)
                }

                Task { @MainActor in
                    self.rawPeaks = peaks
                    self.recomputeBars()
                    self.isAnalyzing = false
                }
            } catch {
                Task { @MainActor in self.isAnalyzing = false }
            }
        }
    }

    private func recomputeBars() {
        let zoomedCount = Int(Double(baseBarCount) * zoomLevel)
        let displayCount = min(zoomedCount, rawPeaks.count)
        guard displayCount > 0 else { bars = []; return }

        var result: [Float] = []
        result.reserveCapacity(displayCount)
        let total = rawPeaks.count
        let chunk = Double(total) / Double(displayCount)
        for i in 0..<displayCount {
            let start = Int(Double(i) * chunk)
            let end = max(start + 1, Int(Double(i + 1) * chunk))
            var maxVal: Float = 0
            for j in start..<min(end, total) {
                if rawPeaks[j] > maxVal { maxVal = rawPeaks[j] }
            }
            result.append(maxVal)
        }
        bars = result
    }

    func setZoom(_ level: Double) {
        zoomLevel = max(1.0, min(4.0, level))
        recomputeBars()
    }
}

// MARK: - 交互式波形编辑器

struct WaveformEditorView: View {
    let url: URL
    let duration: Double
    @ObservedObject var model: WaveformEditorModel

    @State private var trimStart: Double = 0
    @State private var trimEnd: Double = 0
    @State private var cutRanges: [(Double, Double)] = []
    @State private var busyText: String?
    @State private var errorText: String?
    @State private var showCutConfirm = false

    // 拖拽状态
    @State private var dragMode: DragMode = .none
    @State private var dragStartFrac: Double = 0
    @State private var dragEndFrac: Double = 0
    @State private var isDragging = false

    enum DragMode: Equatable {
        case none
        case trimLeft
        case trimRight
        case selectCut
    }

    var body: some View {
        VStack(spacing: 12) {
            toolbar
            waveformCanvas
            infoBar
            actionButtons
        }
        .onAppear {
            if trimEnd <= 0 { trimEnd = duration }
        }
    }

    // MARK: - 工具栏
    private var toolbar: some View {
        HStack(spacing: 12) {
            Label("波形编辑器", systemImage: "scissors")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.text(0.9))
            Spacer()

            HStack(spacing: 6) {
                Button { model.setZoom(model.zoomLevel / 1.25) } label: {
                    Image(systemName: "minus.magnifyingglass").font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.6)).frame(width: 26, height: 26)
                }.buttonStyle(.plain)
                Text("\(Int(model.zoomLevel * 100))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.text(0.5)).frame(width: 36)
                Button { model.setZoom(model.zoomLevel * 1.25) } label: {
                    Image(systemName: "plus.magnifyingglass").font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.6)).frame(width: 26, height: 26)
                }.buttonStyle(.plain)
            }

            Divider().frame(height: 20).overlay(Theme.surface(0.1))

            if !cutRanges.isEmpty {
                Text("\(cutRanges.count) 段删除")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange.opacity(0.8))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glass(radius: 16)
    }

    // MARK: - 波形画布
    private var waveformCanvas: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { context, size in
                    renderWaveform(context: context, size: size)
                }
                .contentShape(Rectangle())

                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in handleDragChanged(value: value, geo: geo) }
                            .onEnded { _ in handleDragEnded() }
                    )

                // 空状态：音频还没分析完 / 文件不可读时给明确提示，而不是一块空白
                if model.bars.isEmpty {
                    VStack(spacing: 6) {
                        if model.isAnalyzing {
                            ProgressView().controlSize(.small)
                            Text("正在分析波形…")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.text(0.4))
                        } else {
                            Image(systemName: "waveform.slash")
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(Theme.text(0.3))
                            Text("波形不可用")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.text(0.45))
                            Text("音频文件可能已移动或无法读取")
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.text(0.3))
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 160)
        .padding(.horizontal, 16)
        .glass(radius: 20)
    }

    private func renderWaveform(context: GraphicsContext, size: CGSize) {
        guard !model.bars.isEmpty, duration > 0 else { return }
        let count = model.bars.count
        let slot = size.width / CGFloat(count)
        let barWidth = max(1.5, slot * 0.6)
        let midY = size.height / 2
        let maxH = size.height - 8

        let trimFracStart = trimStart / duration
        let trimFracEnd = trimEnd / duration

        for (i, value) in model.bars.enumerated() {
            let x = CGFloat(i) * slot + (slot - barWidth) / 2
            let h = max(2.0, CGFloat(min(1, max(0, value))) * maxH)
            let rect = CGRect(x: x, y: midY - h / 2, width: barWidth, height: h)

            let frac = Double(i) / Double(max(1, count - 1))
            let isInCut = cutRanges.contains { r in
                let t = frac * duration
                return t >= r.0 && t <= r.1
            }

            let color: Color = isInCut
                ? Color.red.opacity(0.3)
                : (frac < trimFracStart || frac > trimFracEnd)
                    ? Theme.surface(0.08)
                    : waveColor(t: Double(min(1, value)))

            context.fill(RoundedRectangle(cornerRadius: barWidth / 2).path(in: rect), with: .color(color))
        }

        // 裁剪边界
        let leftX = CGFloat(trimFracStart) * size.width
        let rightX = CGFloat(trimFracEnd) * size.width
        for x in [leftX, rightX] {
            context.stroke(
                Path { p in
                    p.move(to: CGPoint(x: x, y: 0))
                    p.addLine(to: CGPoint(x: x, y: size.height))
                },
                with: .color(Theme.shared.accent.opacity(0.7)), lineWidth: 2
            )
            let handleW = 12.0, handleH = 36.0
            let rect = CGRect(x: x - handleW / 2, y: (size.height - handleH) / 2, width: handleW, height: handleH)
            context.fill(RoundedRectangle(cornerRadius: 6).path(in: rect), with: .color(Theme.shared.accent.opacity(0.9)))
            context.stroke(RoundedRectangle(cornerRadius: 6).path(in: rect), with: .color(Theme.surface(0.5)), lineWidth: 1)
        }

        // 删除区间
        for range in cutRanges {
            let x0 = CGFloat(range.0 / duration) * size.width
            let x1 = CGFloat(range.1 / duration) * size.width
            let rect = CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: size.height)
            context.fill(Path(rect), with: .color(.orange.opacity(0.15)))
            context.stroke(Path(rect), with: .color(.orange.opacity(0.5)), lineWidth: 1)
        }
    }

    // MARK: - 拖拽
    private func handleDragChanged(value: DragGesture.Value, geo: GeometryProxy) {
        let width = max(1, geo.size.width)
        let frac = Double(value.location.x / width)
        let time = frac * duration

        // 首次移动时确定模式
        if dragMode == .none {
            let trimFracStart = trimStart / duration
            let trimFracEnd = trimEnd / duration
            let leftX = trimFracStart * width
            let rightX = trimFracEnd * width
            let handleZone = 15.0
            let startX = Double(value.startLocation.x)

            if abs(startX - leftX) < handleZone {
                dragMode = .trimLeft
            } else if abs(startX - rightX) < handleZone {
                dragMode = .trimRight
            } else {
                dragMode = .selectCut
                dragStartFrac = frac
            }
        }

        isDragging = true

        switch dragMode {
        case .trimLeft:
            trimStart = min(time, trimEnd - 0.1)
        case .trimRight:
            trimEnd = max(time, trimStart + 0.1)
        case .selectCut:
            dragEndFrac = frac
        case .none:
            break
        }
    }

    private func handleDragEnded() {
        if dragMode == .selectCut && isDragging {
            let start = min(dragStartFrac, dragEndFrac) * duration
            let end = max(dragStartFrac, dragEndFrac) * duration
            if end - start > 0.3 {
                cutRanges.append((start, end))
            }
        }
        dragMode = .none
        isDragging = false
    }

    // MARK: - 信息栏
    private var infoBar: some View {
        HStack(spacing: 16) {
            infoCell(label: "起点", value: formatDuration(trimStart))
            Spacer()
            infoCell(label: "保留", value: formatDuration(max(0, trimEnd - trimStart)))
            Spacer()
            infoCell(label: "终点", value: formatDuration(trimEnd))
            Spacer()
            infoCell(label: "删除", value: formatDuration(cutRanges.reduce(0) { $0 + max(0, $1.1 - $1.0) }))
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(Theme.text(0.5))
        .padding(.horizontal, 20)
    }

    private func infoCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(LocalizedStringKey(label)).font(.system(size: 9)).foregroundStyle(Theme.text(0.35))
            Text(value).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text(0.8))
        }
    }

    // MARK: - 操作按钮
    private var actionButtons: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if !cutRanges.isEmpty {
                    Button { showCutConfirm = true } label: {
                        Label("删除选中区间", systemImage: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.4), lineWidth: 1))
                    }.buttonStyle(.plain)
                }

                Button { applyTrim() } label: {
                    Label("应用裁剪", systemImage: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            Theme.shared.accent,
                            in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        )
                }.buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button { removeSilence() } label: {
                    Label("自动去首尾静音", systemImage: "wand.and.stars")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Theme.surface(0.07), in: Capsule())
                }.buttonStyle(.plain)

                Button {
                    cutRanges.removeAll()
                } label: {
                    Label("清除删除选区", systemImage: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text(0.5))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Theme.surface(0.04), in: Capsule())
                }.buttonStyle(.plain)
                .disabled(cutRanges.isEmpty)
            }

            if let busyText {
                Label(busyText, systemImage: "hourglass")
                    .font(.system(size: 11)).foregroundStyle(Theme.text(0.6))
            }
            if let errorText {
                Text(errorText).font(.system(size: 10)).foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: - 操作
    private func removeSilence() {
        busyText = String(localized: "正在检测静音…")
        errorText = nil
        Task.detached(priority: .userInitiated) {
            let range = AudioEditor.detectVoiceRange(url: url)
            await MainActor.run {
                busyText = nil
                guard let range else { errorText = String(localized: "没有检测到有效人声"); return }
                trimStart = range.0
                trimEnd = range.1
            }
        }
    }

    private func applyTrim() {
        let from = trimStart
        let to = trimEnd
        guard to - from > 0.1 else { errorText = String(localized: "裁剪区间太短"); return }
        busyText = String(localized: "正在裁剪…")
        errorText = nil
        Task {
            defer { busyText = nil }
            do {
                let out = try await AudioEditor.trim(url: url, from: from, to: to)
                onApply(out)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func applyCut() {
        busyText = String(localized: "正在删除区间…")
        errorText = nil
        Task {
            defer { busyText = nil }
            do {
                let result = try await AudioEditor.cutRanges(url: url, ranges: cutRanges)
                onApply(result.url)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// 应用回调（由父视图注入）
    var onApply: (URL) -> Void = { _ in }

    // MARK: - 确认弹窗
    @ViewBuilder
    private var cutConfirmOverlay: some View {
        if showCutConfirm {
            Color.black.opacity(0.5).ignoresSafeArea()
                .onTapGesture { showCutConfirm = false }
                .overlay(
                    VStack(spacing: 16) {
                        Text("确认删除选中区间？")
                            .font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text())
                        Text("将删除 \(cutRanges.count) 段，共 \(formatDuration(cutRanges.reduce(0) { $0 + max(0, $1.1 - $1.0) }))")
                            .font(.system(size: 12)).foregroundStyle(Theme.text(0.6))
                        HStack(spacing: 12) {
                            Button("取消") { showCutConfirm = false }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.text(0.7))
                                .padding(.horizontal, 20).padding(.vertical, 8)
                                .background(Theme.surface(0.1), in: Capsule())
                            Button("删除") {
                                showCutConfirm = false
                                applyCut()
                            }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.text())
                                .padding(.horizontal, 20).padding(.vertical, 8)
                                .background(Color.orange.opacity(0.8), in: Capsule())
                        }
                    }
                    .padding(24)
                    .glass(radius: 20)
                )
        }
    }
}
