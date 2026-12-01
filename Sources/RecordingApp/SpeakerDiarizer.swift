import Foundation
import AVFoundation

/// 说话人分离：强声学特征(F0+频谱质心+过零率+能量) + k-means++ 多次重启。
enum SpeakerDiarizer {

    static func assign(url: URL, segments: [TranscriptSegment], speakerCount: Int? = nil) -> [TranscriptSegment] {
        guard segments.count >= 2 else { return segments }
        var feats: [[Double]] = []
        var validIdx: [Int] = []
        for (i, s) in segments.enumerated() {
            let end = i + 1 < segments.count ? segments[i + 1].time : .infinity
            if let f = SpeakerFeatures.extract(url: url, start: s.time, end: end) {
                feats.append(normalize(f))
                validIdx.append(i)
            }
        }
        guard feats.count >= 2 else { return segments }
        // speakerCount = nil → 用轮廓系数自动估计人数
        let k: Int
        if let given = speakerCount {
            k = min(max(2, given), feats.count)
        } else {
            let est = SpeakerCountEstimator.bestK(x: feats, maxK: 4, restarts: 4)
            k = est.k
        }
        let labels = bestKmeans(feats, k: k, restarts: 6)
        var out = segments
        for (j, i) in validIdx.enumerated() { out[i].speaker = "说话人\(labels[j] + 1)" }
        return out
    }

    private static func normalize(_ v: [Double]) -> [Double] {
        let m = max(1e-6, v.map { abs($0) }.max() ?? 1)
        return v.map { $0 / m }
    }

    private static func dist(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<min(a.count, b.count) { let d = a[i] - b[i]; s += d * d }
        return s
    }

    static func bestKmeans(_ x: [[Double]], k: Int, restarts: Int) -> [Int] {
        var bestLabels = [Int](repeating: 0, count: x.count)
        var bestInertia = Double.infinity
        for r in 0..<restarts {
            let (labels, inertia) = kmeans(x, k: k, seed: r)
            if inertia < bestInertia { bestInertia = inertia; bestLabels = labels }
        }
        return bestLabels
    }

    private static func kmeans(_ x: [[Double]], k: Int, seed: Int) -> ([Int], Double) {
        let dim = x[0].count
        // k-means++ 初始化
        var cent: [[Double]] = [x[seed % x.count]]
        while cent.count < k {
            var far = 0; var fd = -1.0
            for (i, p) in x.enumerated() {
                let d = cent.map { dist(p, $0) }.min() ?? 0
                if d > fd { fd = d; far = i }
            }
            cent.append(x[far])
        }
        var labels = [Int](repeating: 0, count: x.count)
        for _ in 0..<25 {
            for (i, p) in x.enumerated() {
                var b = 0; var bd = Double.infinity
                for (c, ct) in cent.enumerated() { let d = dist(p, ct); if d < bd { bd = d; b = c } }
                labels[i] = b
            }
            var sum = [[Double]](repeating: [Double](repeating: 0, count: dim), count: k)
            var cnt = [Int](repeating: 0, count: k)
            for (i, p) in x.enumerated() { let l = labels[i]; cnt[l] += 1; for d in 0..<dim { sum[l][d] += p[d] } }
            for c in 0..<k where cnt[c] > 0 { for d in 0..<dim { cent[c][d] = sum[c][d] / Double(cnt[c]) } }
        }
        var inertia = 0.0
        for (i, p) in x.enumerated() { inertia += dist(p, cent[labels[i]]) }
        return (labels, inertia)
    }
}
