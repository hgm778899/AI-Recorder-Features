import Foundation
import AVFoundation
import SwiftUI

/// 列表内快速试听播放器（单例）：点波形起播、再点暂停、点别行自动切换。
/// 与播放页 `EnginePlayer` 互相独立——列表试听不干扰播放页状态。
/// 内存注意事项：只保留一个 AVAudioFile 句柄，切换行时替换。
extension PreviewPlayer {
    /// 行内渲染所需的状态快照
    struct RowState: Equatable {
        let fraction: Double   // 0~1 播放进度
        let paused: Bool
    }

    /// 某行的当前状态（不在试听返回 nil）
    func rowState(for id: UUID) -> RowState? {
        guard previewingID == id, duration > 0 else { return nil }
        return RowState(fraction: currentSeconds / duration, paused: paused)
    }
}

@MainActor
final class PreviewPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = PreviewPlayer()

    /// 正在试听的录音 id（nil = 空闲）
    @Published private(set) var previewingID: UUID?
    /// 试听进度（秒）
    @Published private(set) var currentSeconds: Double = 0
    /// 是否处于暂停（进度保留，可续播）
    @Published private(set) var paused = false

    private var player: AVAudioPlayer?
    private var duration: Double = 0
    private var ticker: Timer?

    var totalSeconds: Double { duration }

    /// 点按行波形：新行 → 加载并播放；同行 → 播放中则暂停 / 暂停中则续播
    func toggle(url: URL, id: UUID) {
        if previewingID == id {
            // 用自身 paused 状态驱动，而不是查询 player.isPlaying：
            // AVAudioPlayer 的 isPlaying 有启动延迟，反问它会得到不确定结果
            //（测试里表现为偶发「点两次没暂停」）
            guard let player else { return }
            if paused {
                player.play()
                paused = false
                startTicker()
            } else {
                player.pause()
                paused = true
                stopTicker()
            }
            return
        }
        // 切换行：清理旧句柄
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self
        p.prepareToPlay()
        p.play()
        player = p
        duration = p.duration
        previewingID = id
        currentSeconds = 0
        paused = false
        startTicker()
    }

    /// 拖拽波形 seek（比例 0~1）
    func seek(fraction: Double, id: UUID) {
        guard previewingID == id, let player else { return }
        let target = duration * min(1, max(0, fraction))
        player.currentTime = target
        currentSeconds = target
    }

    func stop() {
        player?.stop()
        player = nil
        previewingID = nil
        currentSeconds = 0
        paused = false
        stopTicker()
    }

    private func startTicker() {
        stopTicker()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let player = self.player, player.isPlaying else { return }
                self.currentSeconds = player.currentTime
            }
        }
    }

    private var timer: Timer?

    private func stopTicker() {
        timer?.invalidate()
        timer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.stop()
        }
    }

    deinit {
        player?.stop()
        timer?.invalidate()
    }
}
