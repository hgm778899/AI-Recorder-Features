import Foundation

/// 主题聚类：用语义向量把录音聚成若干主题，返回「标签 → 录音 id 列表」。
/// 标签取自每个簇的关键词（见 SummaryEngine.suggestTitle）。
enum TopicClusterer {

    static func cluster(_ items: [(id: UUID, text: String)],
                        threshold: Double = 0.5,
                        maxClusters: Int = 8) -> [String: [UUID]] {
        var clusters: [(centroid: [Double], ids: [UUID], text: String)] = []

        for item in items {
            guard let v = SemanticSearch.embedding(for: item.text), !v.isEmpty else { continue }

            var bestIdx: Int? = nil
            var bestScore = -1.0
            for (i, c) in clusters.enumerated() {
                let s = SemanticSearch.cosine(v, c.centroid)
                if s > bestScore { bestScore = s; bestIdx = i }
            }

            if let idx = bestIdx, bestScore >= threshold {
                clusters[idx].ids.append(item.id)
                clusters[idx].text += " " + item.text
                let n = Double(clusters[idx].ids.count)
                let old = clusters[idx].centroid
                if old.count == v.count {
                    clusters[idx].centroid = zip(old, v).map { (o, f) in (o * (n - 1) + f) / n }
                } else {
                    // 维度不一致：退化为当前向量，避免越界崩溃
                    clusters[idx].centroid = v
                }
            } else if clusters.count < maxClusters {
                clusters.append((centroid: v, ids: [item.id], text: item.text))
            } else if let idx = bestIdx {
                clusters[idx].ids.append(item.id)
            }
        }

        var result: [String: [UUID]] = [:]
        var usedLabels: [String] = []
        for (i, c) in clusters.enumerated() {
            let base = SummaryEngine.suggestTitle(text: c.text) ?? "主题 \(i + 1)"
            var label = base
            var k = 1
            while usedLabels.contains(label) {
                label = "\(base) \(k)"
                k += 1
            }
            usedLabels.append(label)
            result[label] = c.ids
        }
        return result
    }
}
