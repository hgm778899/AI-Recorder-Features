import SwiftUI

/// 录制过程中的瞬时提示（toast）：暂停/恢复/分段/设备切换/标记等状态变化，
/// 2.5 秒后自动消失。挂在录制页顶层，不阻塞操作。
struct RecorderToast: View {
    /// 当前提示；nil = 不显示
    let message: RecorderToastMessage?
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        if let message {
            HStack(spacing: 8) {
                Image(systemName: message.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(message.tint)
                Text(message.text)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.85))
                    .lineLimit(2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.card.opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.cardBorder, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 24)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// 一条 toast 的内容与语义色
struct RecorderToastMessage: Equatable, Identifiable {
    let id = UUID()
    let icon: String
    let text: String
    let tint: Color

    static func == (a: RecorderToastMessage, b: RecorderToastMessage) -> Bool { a.id == b.id }

    // MARK: - 常用消息

    static func paused(at seconds: Double) -> RecorderToastMessage {
        RecorderToastMessage(icon: "pause.fill", text: "已暂停 · 时长停在 \(formatDuration(seconds))", tint: .orange)
    }

    static func resumed(skip: Double) -> RecorderToastMessage {
        let text = skip >= 1
            ? "已继续 · 暂停的 \(formatDuration(skip)) 未计入"
            : "已继续"
        return RecorderToastMessage(icon: "play.fill", text: text, tint: .green)
    }

    static func segmentSaved(count: Int) -> RecorderToastMessage {
        RecorderToastMessage(icon: "scissors",
                             text: "第 \(count) 段已自动保存，续录中…",
                             tint: .blue)
    }

    static func deviceLost(name: String) -> RecorderToastMessage {
        RecorderToastMessage(icon: "wifi.exclamationmark",
                             text: "「\(name)」已断开，内容已保存",
                             tint: .red)
    }

    static func switchedDevice(name: String) -> RecorderToastMessage {
        RecorderToastMessage(icon: "mic.badge.xmark",
                             text: "已切换到「\(name)」续录",
                             tint: .blue)
    }

    static func marker(count: Int) -> RecorderToastMessage {
        RecorderToastMessage(icon: "bookmark.fill",
                             text: "已打标记（第 \(count) 个）",
                             tint: Theme.shared.accent)
    }

    static func clipping() -> RecorderToastMessage {
        RecorderToastMessage(icon: "exclamationmark.triangle.fill",
                             text: "音量过大，可能削波（爆音）",
                             tint: .red)
    }
}

/// 监听录制状态变化并驱动 toast 的 ViewModel。
/// 挂在录制页顶层；状态由 AudioRecorder 的 @Published 派生，无需侵入 RecorderView 各处。
@MainActor
final class RecorderToastCenter: ObservableObject {
    @Published var message: RecorderToastMessage?

    private var lastPaused: Bool = false
    private var lastSegmentsSaved: Int = 0
    private var lastMarkerCount: Int = 0
    private var lastClipping: Bool = false
    private var dismissTask: Task<Void, Never>?
    private weak var recorder: AudioRecorder?

    /// 累计暂停时长（用于「跳过了多少」提示）
    private var pausedTotal: Double = 0
    private var pausedAt: Date?

    func attach(_ recorder: AudioRecorder) {
        self.recorder = recorder
        lastPaused = recorder.isPaused
        lastSegmentsSaved = recorder.segmentsSaved
        lastMarkerCount = recorder.markerItems.count
        lastClipping = recorder.isClipping
    }

    /// 录制页每帧调用（SwiftUI onChange 或 body 求值时）
    func sync() {
        guard let r = recorder else { return }

        // 暂停 → 显示；恢复 → 显示跳过时长
        if r.isRecording, r.isPaused, !lastPaused {
            pausedAt = Date()
            show(.paused(at: r.durationSeconds))
        } else if r.isRecording, !r.isPaused, lastPaused {
            let skip = pausedAt.map { Date().timeIntervalSince($0) } ?? 0
            pausedTotal += skip
            pausedAt = nil
            show(.resumed(skip: skip))
        }
        lastPaused = r.isPaused

        // 自动分段保存
        if r.segmentsSaved > lastSegmentsSaved {
            show(.segmentSaved(count: r.segmentsSaved))
            lastSegmentsSaved = r.segmentsSaved
        }

        // 打标记
        if r.markerItems.count > lastMarkerCount {
            show(.marker(count: r.markerItems.count))
            lastMarkerCount = r.markerItems.count
        } else if r.markerItems.count < lastMarkerCount {
            // 新一段录音重置了标记
            lastMarkerCount = r.markerItems.count
        }

        // 削波（去抖：削波结束后 2 秒内不重复提示）
        if r.isClipping, !lastClipping {
            show(.clipping())
        }
        lastClipping = r.isClipping

        // 设备断开 → 保存提示
        if let lost = r.inputLostEvent {
            show(.deviceLost(name: lost.lostDeviceName))
            r.inputLostEvent = nil
        }
    }

    /// 录音开始时清零状态
    func reset() {
        lastPaused = false
        lastSegmentsSaved = 0
        lastMarkerCount = 0
        lastClipping = false
        pausedTotal = 0
        pausedAt = nil
        message = nil
    }

    private func show(_ m: RecorderToastMessage) {
        dismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            message = m
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                self?.message = nil
            }
        }
    }
}
