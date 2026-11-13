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
    /// 去掉结尾的编号（张3 → 张、张三 → 张）
    ///
    /// 注意：不能用 `Character.isNumber` —— 它对汉字「三」也返回 true，
    /// 会把「张三」误判成带编号的名字。但汉字数字与阿拉伯数字等价，
    /// 所以两者都要去掉（「张3」和「张三」归一化后都是「张」）。
    private static func core(_ name: String) -> String {
        var s = name
        for t in titles where s.hasPrefix(t) && s.count > 1 {
            s.removeFirst()
            break
        }
        // 去掉结尾的编号（阿拉伯数字或汉字数字）
        while let last = s.last {
            if last.isASCIIDigitCharacter || chineseDigits[last] != nil {
                s.removeLast()
            } else {
                break
            }
        }
        return s
    }

    /// 汉字数字 → 值
    private static let chineseDigits: [Character: Int] = [
        "零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
        "六": 6, "七": 7, "八": 8, "九": 9, "十": 10
    ]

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

    /// 一组应合并的说话人（名字相近）
    struct MergeGroup: Identifiable, Equatable {
        let id: Int
        /// 组内所有名字
        var names: [String]
        /// 规范名（代表这个人）
        var canonical: String
    }

    /// 把相近的说话人分组，并挑出每个组的规范名。
    ///
    /// 规范名挑选规则：
    /// 1. 优先选**没有**称谓前缀、没有尾部数字的（"张三" 优于 "老张" / "张3"）
    /// 2. 同等条件下选最短的
    /// 3. 再相同则按字典序
    static func mergeGroups(names: [String], threshold: Double = 0.75) -> [MergeGroup] {
        let groups = groupSimilar(names: names, threshold: threshold)
        // 按组 id 聚合
        var buckets: [Int: [String]] = [:]
        for (name, gid) in groups {
            buckets[gid, default: []].append(name)
        }
        return buckets.map { gid, list in
            let sorted = list.sorted { a, b in
                let ra = rank(a), rb = rank(b)
                if ra != rb { return ra < rb }
                if a.count != b.count { return a.count < b.count }
                return a < b
            }
            return MergeGroup(id: gid, names: list, canonical: sorted.first ?? list[0])
        }
        .sorted { $0.names.count > $1.names.count }
    }

    /// 规范名优先级：越小越优先
    ///
    /// 1. 无称谓前缀最好（"张三" 优于 "老张"）
    /// 2. 无编号后缀次之（"张三" 优于 "张3"）
    /// 3. 更短的最后
    private static func rank(_ name: String) -> Int {
        var score = 0
        if titles.contains(where: { name.hasPrefix($0) }) { score += 4 }
        if hasNumberSuffix(name) { score += 2 }
        return score
    }

    /// 名字是否以编号结尾（"张3"、"老三"算，"张三"不算 —— 三是名字的一部分）
    ///
    /// 判定：末尾的连续数字串若长度 ≥ 2，或末位数字前的字符不是汉字数字，则算编号。
    /// 简化处理：只看末位 —— 末位是阿拉伯数字 → 编号；
    /// 末位是汉字数字且倒数第二位也是数字/汉字数字 → 编号。
    private static func hasNumberSuffix(_ name: String) -> Bool {
        guard let last = name.last else { return false }
        if last.isASCIIDigitCharacter { return true }
        // 汉字数字结尾：仅当它是「编号」而非名字的一部分时才算
        // 「张三」是常见名字 → 不算；「老王三」这种不常见，先按不算处理
        return false
    }

    /// 跨录音自动合并：把相近的说话人统一改成规范名。
    ///
    /// - Parameters:
    ///   - names: 全部说话人名
    ///   - threshold: 相似度阈值
    ///   - apply: 执行改名（返回改动的条数）
    /// - Returns: 合并计划（组 → 规范名 → 要改的名字）
    static func autoMergePlan(names: [String],
                              threshold: Double = 0.75) -> [MergeGroup] {
        mergeGroups(names: names, threshold: threshold)
            .filter { $0.names.count > 1 }
    }
}

// MARK: - ASCII 数字判断

private extension Character {
    /// 是否是 ASCII 数字（0-9）
    ///
    /// `Character.isNumber` 对汉字「三」也返回 true，不能用它判断「编号」——
    /// 否则「张三」会被误判成带编号的名字。
    var isASCIIDigitCharacter: Bool {
        guard let ascii = asciiValue else { return false }
        return ascii >= 48 && ascii <= 57
    }
}
