import Foundation

/// 说话人名称的模糊匹配与改名建议。
///
/// 场景：转写结果里出现「张3」「老张」这类称呼，实际上和「张三」是同一个人。
/// 这里用编辑距离 + 数字/称谓归一化给出候选建议，用户点一下就能统一。
enum SpeakerNameMatcher {

    /// 一个改名建议
    struct Suggestion: Identifiable, Equatable {
        let id = UUID()
        /// 建议的新名字
        let name: String
        /// 相似度（0~1）
        var score: Double
        /// 匹配原因
        var reason: String
    }

    /// 常用称谓（改名时忽略这些差异）
    private static let titles = ["老", "小", "阿", "大"]
    /// 去掉称谓和数字后的核心部分
    private static func core(_ name: String) -> String {
        var s = name
        for t in titles where s.hasPrefix(t) && s.count > 1 {
            s.removeFirst()
            break
        }
        // 去掉结尾的数字（张3 → 张）
        while let last = s.last, last.isNumber {
            s.removeLast()
        }
        return s
    }

    /// 归一化（用于比较）
    private static func normalized(_ name: String) -> String {
        core(name).lowercased()
    }

    /// 编辑距离
    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        var curr = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            curr[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[y.count]
    }

    /// 归一化相似度（0~1）
    static func similarity(_ a: String, _ b: String) -> Double {
        let na = normalized(a), nb = normalized(b)
        guard !na.isEmpty, !nb.isEmpty else { return 0 }
        if na == nb { return 1.0 }
        let d = levenshtein(na, nb)
        let m = max(na.count, nb.count)
        guard m > 0 else { return 0 }
        return max(0, 1 - Double(d) / Double(m))
    }

    /// 为一个名字找候选建议
    ///
    /// - Parameters:
    ///   - name: 当前名字
    ///   - candidates: 其他可选名字（全部录音里出现过的说话人）
    ///   - threshold: 相似度阈值
    /// - Returns: 按相似度降序的建议
    static func suggestions(for name: String,
                           candidates: [String],
                           threshold: Double = 0.5) -> [Suggestion] {
        var out: [Suggestion] = []
        for c in candidates where c != name {
            let score = similarity(name, c)
            guard score >= threshold else { continue }
            out.append(Suggestion(name: c, score: score, reason: reason(for: name, c)))
        }
        return out.sorted { $0.score > $1.score }
    }

    /// 匹配原因（说明为什么相似）
    static func reason(for name: String, _ candidate: String) -> String {
        let nc = core(name), cc = core(candidate)
        if nc == cc, nc != name || cc != candidate {
            return String(localized: "只是称谓/编号不同")
        }
        if normalized(name) == normalized(candidate) {
            return String(localized: "读音接近")
        }
        let d = levenshtein(normalized(name), normalized(candidate))
        return String(localized: "只差 \(d) 个字")
    }

    /// 把一组说话人按相似度做并查集分组（名字相近的归为同一人）
    ///
    /// - Parameters:
    ///   - names: 全部说话人名
    ///   - threshold: 相似度阈值
    /// - Returns: 每个名字所属的组 id
    static func groupSimilar(names: [String], threshold: Double = 0.75) -> [String: Int] {
        var parent = Array(names.indices)
        func find(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            var c = i
            while parent[c] != c { let n = parent[c]; parent[c] = r; c = n }
            return r
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in 0..<names.count {
            for j in (i + 1)..<names.count {
                if similarity(names[i], names[j]) >= threshold {
                    union(i, j)
                }
            }
        }
        var result: [String: Int] = [:]
        for (i, n) in names.enumerated() {
            result[n] = find(i)
        }
        return result
    }
}
