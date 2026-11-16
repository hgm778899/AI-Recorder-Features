import Foundation

// ── 逻辑回归测试（不依赖 App 运行，直接编译真实实现）─────────────────
//
// 覆盖：转写搜索 / 搜索聚合 / 多格式导出 / 说话人匹配 / 合并影响 /
//       多维表格 CSV / 模板序列化 / 分享链接 / HTML 主题 / 联系人导出 /
//       纠错历史快照 / 增量文本算法
//
// 运行：Tests/Logic/run.sh

var failures: [String] = []
func check(_ cond: Bool, _ msg: String) {
    if !cond { failures.append(msg); print("  ✗ \(msg)") }
}


/// 按 CSV 规则数一行的列数（引号内逗号不算分隔符，空字段也占一列）
func csvFieldCount(_ line: String) -> Int {
    var count = 1
    var inQuotes = false
    var i = line.startIndex
    while i < line.endIndex {
        let c = line[i]
        if c == "\"" {
            let next = line.index(after: i)
            if inQuotes, next < line.endIndex, line[next] == "\"" {
                i = next
            } else {
                inQuotes.toggle()
            }
        } else if c == ",", !inQuotes {
            count += 1
        }
        i = line.index(after: i)
    }
    return count
}

@main
struct LogicTests {
    @MainActor static func main() {
    // MARK: - 1. 转写搜索（精确/正则/模糊/跨段）
    print("=== 1. 转写搜索（精确/正则/模糊/跨段）===")
    let segs = [
        TranscriptSegment(time: 0, text: "今天我们讨论三个方向。"),
        TranscriptSegment(time: 6.5, text: "第一是方言识别，要覆盖黄山话。"),
        TranscriptSegment(time: 32, text: "第二是转写准确率，电流声要解决。")
    ]
    check(TranscriptSearch.search(query: "方言", segments: segs).count == 1, "精确搜索命中 1")
    check(TranscriptSearch.search(query: "第[一二]是", segments: segs, mode: .regex).count == 2, "正则命中 2")
    check(TranscriptSearch.search(query: "黄石话", segments: segs, mode: .fuzzy).count >= 1, "模糊命中近似词")
    check(TranscriptSearch.search(query: "黄石话", segments: segs, mode: .plain).isEmpty, "精确不命中近似词")
    check(TranscriptSearch.validateRegex("[bad") != nil, "非法正则报错")
    let cross = [TranscriptSegment(time: 0, text: "我们决定下周"), TranscriptSegment(time: 5, text: "发布新产品")]
    check(TranscriptSearch.crossSegmentMatches(query: "下周发布", segments: cross).count == 1, "跨段匹配命中")
    let en = [TranscriptSegment(time: 0, text: "Hello HELLO hello")]
    check(TranscriptSearch.search(query: "hello", segments: en).count == 3, "忽略大小写命中 3")
    check(TranscriptSearch.search(query: "hello", segments: en, mode: .plain, caseSensitive: true).count == 1, "区分大小写命中 1")

    // MARK: - 2. 搜索聚合统计
    print("=== 2. 搜索聚合统计 ===")
    let gid1 = UUID(), gid2 = UUID()
    let groups = [
        GlobalSearch.Group(recordingID: gid1, recordingTitle: "会议一", results: [
            .init(recordingID: gid1, recordingTitle: "会议一", segmentID: "a", time: 100, snippet: "方言", context: "讨论方言"),
            .init(recordingID: gid1, recordingTitle: "会议一", segmentID: "b", time: 3700, snippet: "识别", context: "识别率")
        ]),
        GlobalSearch.Group(recordingID: gid2, recordingTitle: "会议二", results: [
            .init(recordingID: gid2, recordingTitle: "会议二", segmentID: "c", time: 7300, snippet: "方言", context: "方言词库")
        ])
    ]
    let ov = SearchAggregation.overview(groups: groups)
    check(ov.totalHits == 3, "总命中 3，实际 \(ov.totalHits)")
    check(ov.recordingCount == 2, "录音数 2")
    check(abs(ov.averagePerRecording - 1.5) < 0.001, "平均 1.5")
    check(ov.topSource?.title == "会议一", "最活跃是会议一")
    let hours = SearchAggregation.byTime(groups: groups, granularity: .hour)
    check(hours.count == 3, "3 个小时桶")
    check(hours[0].count == 1 && hours[2].count == 1, "分桶计数正确")
    let src = SearchAggregation.bySource(groups: groups)
    check(src[0].count == 2, "来源排序：多的在前")

    // MARK: - 3. 搜索结果导出格式
    print("=== 3. 导出格式 ===")
    let csv = SearchResultExporter.csv(groups: groups, query: "方言")
    check(csv.hasPrefix("\u{FEFF}"), "CSV 有 BOM")
    check(csv.contains("\r\n"), "CSV 用 CRLF")
    check(csv.split(separator: "\r\n").count == 4, "CSV 1 表头 + 3 行")
    let md = SearchResultExporter.markdown(groups: groups, query: "方言")
    check(md.contains("## 统计概览"), "MD 含统计")
    check(md.contains("| 01:40 |"), "MD 含时间列（100s→01:40）")
    let json = try! SearchResultExporter.json(groups: groups, query: "方言")
    let obj = try! JSONSerialization.jsonObject(with: json) as! [String: Any]
    check((obj["totalHits"] as? Int) == 3, "JSON totalHits 3")
    check((obj["stats"] as? [String: Any]) != nil, "JSON 含 stats")
    let html = SearchResultExporter.html(groups: groups, query: "方言")
    check(html.hasPrefix("<!DOCTYPE html>"), "HTML doctype")
    check(html.contains("<svg"), "HTML 内嵌 SVG 图表")
    check(html.contains("</svg>"), "SVG 闭合")
    let xssGroups = [GlobalSearch.Group(recordingID: UUID(), recordingTitle: "<script>x</script>", results: [
        .init(recordingID: UUID(), recordingTitle: "<script>", segmentID: nil, time: 0, snippet: "a&b", context: "<img>")
    ])]
    let xss = SearchResultExporter.html(groups: xssGroups, query: "q")
    check(!xss.contains("<script>"), "HTML 转义脚本标签")
    check(xss.contains("&lt;script&gt;"), "HTML 转义为实体")
    for f in SearchResultExporter.Format.allCases {
        let url = try! SearchResultExporter.write(groups: groups, query: "方言", format: f)
        let size = (try? Data(contentsOf: url).count) ?? 0
        check(size > 20, "\(f.title) 写出非空（\(size) 字节）")
    }

    // MARK: - 4. 说话人模糊匹配
    print("=== 4. 说话人模糊匹配 ===")
    check(SpeakerNameMatcher.similarity("张3", "张三") == 1.0, "张3 ≡ 张三")
    check(SpeakerNameMatcher.similarity("老张", "张三") == 1.0, "老张 ≡ 张三")
    let plan = SpeakerNameMatcher.autoMergePlan(names: ["张3", "张三", "老张", "李四"])
    check(plan.count == 1, "1 个合并组")
    check(plan.first?.canonical == "张三", "规范名是张三")
    check(plan.first?.names.count == 3, "组内 3 个名字")
    check(SpeakerNameMatcher.autoMergePlan(names: ["甲", "乙"]).isEmpty, "无相近名不产生计划")

    // MARK: - 5. SVG 图表
    print("=== 5. SVG 图表 ===")
    let bar = SVGCharts.barChart(items: [("a", 3), ("b", 1)])
    check(bar.contains("<svg") && bar.contains("</svg>"), "柱状图结构完整")
    check(SVGCharts.barChart(items: []).isEmpty, "空数据返回空")
    check(SVGCharts.miniBar(ratio: 0.5).contains("width=\"30\""), "miniBar 50%")
    check(SVGCharts.miniBar(ratio: 9).contains("width=\"60\""), "miniBar 越界夹取")
    check(!SVGCharts.barChart(items: [("<x>", 1)]).contains("<x>"), "SVG 转义")

    // MARK: - 6. 合并影响范围
    print("=== 6. 合并影响范围 ===")
    let recA = RecordingStore.Recording(title: "会议一", transcript: nil, segments: [
        TranscriptSegment(time: 0, text: "a", speaker: "张3"),
        TranscriptSegment(time: 5, text: "b", speaker: "张三"),
        TranscriptSegment(time: 9, text: "c", speaker: "老张")
    ])
    let recB = RecordingStore.Recording(title: "会议二", transcript: nil, segments: [
        TranscriptSegment(time: 0, text: "d", speaker: "张三"),
        TranscriptSegment(time: 3, text: "e", speaker: "李四")
    ])
    let grp = SpeakerNameMatcher.MergeGroup(id: 0, names: ["张3", "张三", "老张"], canonical: "张三")
    let impact = SpeakerClustering.mergeImpact(group: grp, recordings: [recA, recB])
    check(impact.recordingCount == 2, "影响 2 条录音，实际 \(impact.recordingCount)")
    check(impact.segmentCount == 4, "影响 4 个段落，实际 \(impact.segmentCount)")
    check(impact.renamedFrom.sorted() == ["张3", "老张"].sorted(), "改名清单正确：\(impact.renamedFrom)")
    let impactText = SpeakerClustering.mergeImpactText(group: grp, recordings: [recA, recB])
    check(impactText.contains("2 条录音"), "影响文案含录音数")
    check(impactText.contains("张三"), "影响文案含目标名")

    // MARK: - 7. 多维表格 CSV
    print("=== 7. 多维表格 CSV ===")
    let tableRec = RecordingStore.Recording(
        title: "会议,含逗号", transcript: String(repeating: "字", count: 2500),
        segments: [TranscriptSegment(time: 0, text: "a", speaker: "张三"),
                   TranscriptSegment(time: 5, text: "b", speaker: "李四")],
        duration: 300
    )
    let tableCSV = TableCSVExporter.csv(records: [tableRec])
    check(!tableCSV.hasPrefix("\u{FEFF}"), "CSV 文本本身不含 BOM（写文件时才补）")
    check(tableCSV.contains("\r\n"), "CSV 用 CRLF")
    check(tableCSV.contains("\"会议,含逗号\""), "逗号字段被引号包裹")
    check(tableCSV.contains("张三、李四"), "说话人去重拼接")
    check(tableCSV.contains("…"), "超长转写被截断")
    let tableLines = tableCSV.split(separator: "\r\n")
    check(tableLines.count == 2, "1 表头 + 1 行，实际 \(tableLines.count)")
    // 用 CSV 规则数列（引号内的逗号不算分隔符，空字段要算一列）
    let headerCols = csvFieldCount(String(tableLines[0]))
    let rowCols = csvFieldCount(String(tableLines[1]))
    check(headerCols == TableCSVExporter.columns.count, "表头列数 == 列定义数（\(headerCols)）")
    check(headerCols == rowCols, "表头列数(\(headerCols)) 与数据列数(\(rowCols)) 一致")
    let csvTmp = FileManager.default.temporaryDirectory.appendingPathComponent("logictest-csv.csv")
    try? FileManager.default.removeItem(at: csvTmp)
    try! TableCSVExporter.write(records: [tableRec], to: csvTmp)
    let csvRaw = try! Data(contentsOf: csvTmp)
    check(csvRaw.starts(with: [0xEF, 0xBB, 0xBF]), "写出文件带 UTF-8 BOM")
    check(csvRaw.count > 100, "写出文件非空")

    // MARK: - 8. 模板序列化往返
    print("=== 8. 模板序列化往返 ===")
    let tpl = SummaryTemplate(name: "周会", icon: "flag.fill",
                               sections: [SummarySection(kind: .summary, title: "概要"),
                                          SummarySection(kind: .actions, title: "行动项")],
                               prompt: "你是周会助手")
    let bundle = TemplateBundle(version: 1, exportedAt: Date(), templates: [tpl])
    let tdata = try! JSONEncoder().encode(bundle)
    let tback = try! JSONDecoder().decode(TemplateBundle.self, from: tdata)
    check(tback.templates.count == 1, "模板数量")
    check(tback.templates[0].name == "周会", "模板名")
    check(tback.templates[0].sections[1].kind == .actions, "分区类型")
    check(tback.templates[0].sections[1].title == "行动项", "分区标题")

    // MARK: - 9. 分享链接往返
    print("=== 9. 分享链接往返 ===")
    let link = TemplateShareLink.encode([tpl])
    check(link != nil, "生成链接")
    let decoded = try! TemplateShareLink.decode(link!)
    check(decoded.first?.name == "周会", "链接解码模板名")
    check(decoded.first?.sections.count == 2, "链接解码分区数")
    check(TemplateShareLink.isShareLink(link!), "识别为分享链接")
    check(!TemplateShareLink.isShareLink("https://x.com"), "普通链接不识别")

    // MARK: - 10. HTML 主题 Codable
    print("=== 10. HTML 主题 Codable ===")
    var theme = SearchResultExporter.HTMLTheme(accent: "#FF375F")
    theme.radius = 14; theme.fontSize = 17; theme.showToggleButton = true
    theme.customVariables = ["--my-var": "42px"]
    let thData = try! JSONEncoder().encode(theme)
    let thBack = try! JSONDecoder().decode(SearchResultExporter.HTMLTheme.self, from: thData)
    check(thBack == theme, "主题往返一致（含自定义变量）")
    let css = thBack.customCSS
    check(css.contains("--my-var: 42px;"), "自定义变量注入 CSS")

    // MARK: - 11. 联系人导出
    print("=== 11. 联系人导出 ===")
    let cluster = SpeakerClustering.Cluster(name: "张,三", samples: [
        SpeakerClustering.Sample(recordingID: UUID(), rawSpeaker: "说话人1",
                                 totalDuration: 120, feature: [], isNamed: false)
    ], centroid: [])
    let vcard = ContactExporter.vCard(clusters: [cluster])
    check(vcard.contains("BEGIN:VCARD") && vcard.contains("END:VCARD"), "vCard 结构")
    check(vcard.contains("FN:张\\,三"), "vCard 逗号转义")
    check(vcard.contains("NOTE:"), "vCard 含备注")
    let contactCSV = ContactExporter.csv(clusters: [cluster])
    check(contactCSV.hasPrefix("\u{FEFF}"), "联系人 CSV BOM")
    check(contactCSV.contains("\"张,三\""), "联系人 CSV 引号包裹")

    // MARK: - 12. 纠错历史快照
    print("=== 12. 纠错历史快照 ===")
    let c1 = SpeakerClustering.Cluster(name: "人物 A", samples: [
        SpeakerClustering.Sample(recordingID: UUID(), rawSpeaker: "说话人1",
                                 totalDuration: 60, feature: [], isNamed: false)
    ], centroid: [])
    let snap = ClusterEditHistory.snapshot([c1])
    check(snap.count == 1, "快照数量")
    check(snap[0].name == "人物 A", "快照保留名字")
    check(snap[0].members.first?.rawSpeaker == "说话人1", "快照保留成员")
    let restored = ClusterEditHistory.restore(snap)
    check(restored.first?.name == "人物 A", "还原名字")
    check(restored.first?.samples.count == 1, "还原成员数")

    // MARK: - 13. 增量文本算法
    print("=== 13. 增量文本算法 ===")
    check(IncrementalText.appendedDelta(old: "", new: "今天开会") == "今天开会", "首次全量")
    check(IncrementalText.appendedDelta(old: "今天开会", new: "今天开会追加") == "追加", "追加取增量")
    check(IncrementalText.appendedDelta(old: "今天开会", new: "今天开会") == "", "无变化")
    check(IncrementalText.appendedDelta(old: "今天开会讨论", new: "今天开会") == "", "变短且是前缀 → 无新增")
    check(IncrementalText.appendedDelta(old: "今天开会了了", new: "今天开会了") == "", "变短再增长 → 正确取增量")
    check(IncrementalText.appendedDelta(old: "重点是方言", new: "重点是黄山话") == "黄山话", "改写尾部")
    check(IncrementalText.appendedDelta(old: "abcxyz", new: "完全重写") == "完全重写", "完全重写取全部")
    check(IncrementalText.appendedDelta(old: "重点", new: "重点是") == "是", "逐字追加")
    check(IncrementalText.appendedDelta(old: "重点是", new: "重点是方言") == "方言", "词级追加")
    check(IncrementalText.appendedDelta(old: "识别重点是方言", new: "识别重点是方言识别") == "识别", "长句增量")
    check(IncrementalText.appendedDelta(old: "abc", new: "") == "", "空结果")

        // MARK: - 14. 场景预设
        print("=== 14. 场景预设 ===")
        check(ScenePreset.splitWords("重点, 决定、待办；结论 风险").count == 5, "按中英文标点切词")
        check(ScenePreset.splitWords("   ").isEmpty, "空串切出空数组")
        check(ScenePreset.splitWords(" 重点 ,, ").count == 1, "忽略空项")
        let builtIns = ScenePresetStore.builtIns
        check(builtIns.count == 3, "内置 3 个预设")
        check(Set(builtIns.map(\.id)).count == 3, "内置预设 id 不重复")
        check(builtIns.allSatisfy { $0.isBuiltIn }, "内置标记正确")
        check(builtIns.allSatisfy { !$0.name.isEmpty && !$0.icon.isEmpty }, "内置预设都有名字和图标")
        let presetStore = ScenePresetStore.shared
        let custom = ScenePreset(id: "custom.test", name: "测试", icon: "bolt")
        presetStore.add(custom)
        check(presetStore.presets.contains(custom), "新增自定义预设")
        var edited = custom
        edited.name = "改名了"
        edited.enableAGC = true
        presetStore.update(edited)
        check(presetStore.presets.first(where: { $0.id == "custom.test" })?.name == "改名了", "更新自定义预设")
        check(presetStore.presets.first(where: { $0.id == "custom.test" })?.enableAGC == true, "更新开关")
        presetStore.remove(id: "custom.test")
        check(!presetStore.presets.contains(custom), "删除自定义预设")
        presetStore.remove(id: "builtin.meeting")
        check(presetStore.presets.contains(where: { $0.id == "builtin.meeting" }), "内置预设删不掉")

        // MARK: - 15. 自我介绍识别
        print("=== 15. 自我介绍识别 ===")
        check(SelfIntroDetector.extractName(from: "我是张三，负责后端") == "张三", "我是 + 名字")
        check(SelfIntroDetector.extractName(from: "我叫李四") == "李四", "我叫 + 名字")
        check(SelfIntroDetector.extractName(from: "本人是王五") == "王五", "本人是 + 名字")
        check(SelfIntroDetector.extractName(from: "这里是赵六，请记录") == "赵六", "这里是 + 名字")
        check(SelfIntroDetector.extractName(from: "我是张三。") == "张三", "句号截断")
        check(SelfIntroDetector.extractName(from: "今天天气不错") == nil, "不是自我介绍")
        check(SelfIntroDetector.extractName(from: "我是") == nil, "没有名字")
        check(SelfIntroDetector.extractName(from: "我是张") == nil, "一个字不算名字")
        check(SelfIntroDetector.extractName(from: "我是12345") == nil, "数字不算名字")
        check(SelfIntroDetector.extractName(from: "") == nil, "空句")
        let introSegs = [
            TranscriptSegment(time: 0, text: "大家好", speaker: "说话人 1"),
            TranscriptSegment(time: 3, text: "我是张三，负责后端", speaker: "说话人 1"),
            TranscriptSegment(time: 9, text: "我是李四", speaker: "说话人 2"),
            TranscriptSegment(time: 12, text: "我是张三 again", speaker: "说话人 1")
        ]
        let introSug = SelfIntroDetector.detect(in: introSegs)
        check(introSug.count == 2, "识别出 2 个不同名字，实际 \(introSug.count)")
        check(introSug.first?.name == "张三", "第一个是张三")
        check(introSug.first?.speaker == "说话人 1", "带出说话人")
        check(introSug.last?.name == "李四", "第二个是李四")
        check(SelfIntroDetector.detect(in: []).isEmpty, "空段落无建议")

        // MARK: - 结果
        print("")
    if failures.isEmpty {
        print("✅ 逻辑回归全部通过（15 组 / 95+ 断言）")
    } else {
        print("❌ \(failures.count) 项失败")
        for f in failures { print("   - \(f)") }
        exit(1)
    }

    }
}
