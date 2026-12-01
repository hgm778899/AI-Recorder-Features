import Foundation

/// 说话人数量自动估计（纯逻辑，可测）：对特征向量扫 k，用轮廓系数（silhouette）选最优。
/// 之前 PlayerView 的「自动分配说话人」是 i%2 轮转占位；SpeakerDiarizer 需要外部给定 k，
/// 这里补上「从数据自动估计 k」的一环。
enum SpeakerCountEstimator {

    /// 轮廓系数：样本与同簇平均距离 a、与最近异簇平均距离 b，s = (b-a)/max(a,b)，均值即总分。
    /// 返回 -1（最差）到 1（最好）。
    static func silhouette(x: [[Double]], labels: [Int]) -> Double {
        let n = x.count
        guard n >= 2 else { return -1 }
        // 按簇聚合索引
        var clusters: [Int: [Int]] = [:]
        for (i, l) in labels.enumerated() { clusters[l, default: []].append(i) }
        // 只有一个簇时轮廓系数无意义
        guard clusters.count >= 2 else { return -1 }

        func avgDist(_ i: Int, _ group: [Int]) -> Double {
            guard !group.isEmpty else { return 0 }
            var sum = 0.0
            var cnt = 0
            for j in group where j != i {
                sum += euclidean(x[i], x[j])
                cnt += 1
            }
            return cnt > 0 ? sum / Double(cnt) : 0
        }

        var total = 0.0
        var counted = 0
        for i in 0..<n {
            let own = labels[i]
            let a = avgDist(i, clusters[own] ?? [])
            // b：与其他每个簇的平均距离取最小
            var b = Double.infinity
            for (l, members) in clusters where l != own {
                let d = avgDist(i, members)
                if d < b { b = d }
            }
            guard b.isFinite, b > 0 || a > 0 else { continue }
            let s = (b - a) / max(a, b)
            total += s
            counted += 1
        }
        return counted > 0 ? total / Double(counted) : -1
    }

    /// 扫 k=2...maxK，返回轮廓系数最高的 k（及得分）
    static func bestK(x: [[Double]], maxK: Int = 4, restarts: Int = 4)
        -> (k: Int, score: Double, labels: [Int]) {
        let n = x.count
        let upper = max(2, min(maxK, n - 1))
        var best = (k: 2, score: -Double.infinity, labels: [Int](repeating: 0, count: n))
        for k in 2...upper {
            let labels = SpeakerDiarizer.bestKmeans(x, k: k, restarts: restarts)
            let score = silhouette(x: x, labels: labels)
            if score > best.score {
                best = (k, score, labels)
            }
        }
        return best
    }

    static func euclidean(_ a: [Double], _ b: [Double]) -> Double {
        var sum = 0.0
        for i in 0..<min(a.count, b.count) { let d = a[i] - b[i]; sum += d * d }
        return sum.squareRoot()
    }
}
