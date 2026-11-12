import Foundation
import AVFoundation
import SwiftUI

/// 声纹注册：提取声学特征向量，注册姓名后把"说话人N"映射为真实姓名。
@MainActor
final class VoiceprintStore: ObservableObject {
    static let shared = VoiceprintStore()
    @Published var names: [String] = []

    private var prints: [String: [Double]] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: "voiceprints"),
           let map = try? JSONDecoder().decode([String: [Double]].self, from: data) {
            prints = map
            names = Array(map.keys).sorted()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prints) {
            UserDefaults.standard.set(data, forKey: "voiceprints")
        }
        names = Array(prints.keys).sorted()
    }

    /// 用一条录音注册声纹
    func register(name: String, url: URL) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let f = Self.feature(url: url, start: 0, end: .infinity) else { return }
        prints[n] = f
        save()
    }

    func remove(_ name: String) { prints.removeValue(forKey: name); save() }

    /// 已注册的声纹特征（供跨录音聚类作为锚点）
    var namedPrints: [String: [Double]] { prints }

    /// 给分段命名：匹配最近声纹，否则保留原说话人
    func nameSegments(url: URL, segments: [TranscriptSegment]) -> [TranscriptSegment] {
        guard !prints.isEmpty else { return segments }
        var out = segments
        for (i, s) in segments.enumerated() {
            let end = i + 1 < segments.count ? segments[i + 1].time : .infinity
            guard let f = Self.feature(url: url, start: s.time, end: end) else { continue }
            var best: String?; var bd = Double.infinity
            for (name, vec) in prints {
                let d = Self.dist(f, vec)
                if d < bd { bd = d; best = name }
            }
            if bd < 0.35, let best { out[i].speaker = best }
        }
        return out
    }

    // 特征：与说话人分离共用强特征（F0+频谱质心+过零率+能量）
    private static func feature(url: URL, start: Double, end: Double) -> [Double]? {
        SpeakerFeatures.extract(url: url, start: start, end: end)
    }

    private static func dist(_ a: [Double], _ b: [Double]) -> Double {
        // 归一化后欧氏距离
        let na = norm(a), nb = norm(b)
        var s = 0.0
        for i in 0..<min(na.count, nb.count) { let d = na[i] - nb[i]; s += d * d }
        return sqrt(s)
    }
    private static func norm(_ v: [Double]) -> [Double] {
        let m = max(1e-6, v.map { abs($0) }.max() ?? 1)
        return v.map { $0 / m }
    }
}
