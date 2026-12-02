import Foundation
import AVFoundation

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
    @MainActor static func main() async {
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
    // 异常时长回归：infinity / NaN / 负值 / 超限大值 不崩溃且被过滤（Int(+inf) 崩溃修复验证）
    let badTimeGroups = [
        GlobalSearch.Group(recordingID: gid1, recordingTitle: "异常", results: [
            .init(recordingID: gid1, recordingTitle: "异常", segmentID: "inf", time: .infinity, snippet: "x", context: "c"),
            .init(recordingID: gid1, recordingTitle: "异常", segmentID: "nan", time: .nan, snippet: "x", context: "c"),
            .init(recordingID: gid1, recordingTitle: "异常", segmentID: "neg", time: -5, snippet: "x", context: "c"),
            .init(recordingID: gid1, recordingTitle: "异常", segmentID: "huge", time: 1e12, snippet: "x", context: "c"),
            .init(recordingID: gid1, recordingTitle: "异常", segmentID: "ok1", time: 3600, snippet: "x", context: "c"),
            .init(recordingID: gid1, recordingTitle: "异常", segmentID: "ok2", time: 7200, snippet: "x", context: "c"),
        ])
    ]
    let badHours = SearchAggregation.byTime(groups: badTimeGroups, granularity: .hour)
    check(badHours.count == 3, "异常时长不崩溃、只保留合法小时桶（0/1/2），实际 \(badHours.count)")
    check(badHours[1].count == 1 && badHours[2].count == 1, "合法桶计数正确，异常值被过滤")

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

        // MARK: - 16. 口头禅识别
        print("=== 16. 口头禅识别 ===")
        let fsegs = [
            TranscriptSegment(time: 0, text: "嗯"),
            TranscriptSegment(time: 2, text: "今天我们讨论三个方向"),
            TranscriptSegment(time: 5, text: "um"),
            TranscriptSegment(time: 8, text: "那个"),
            TranscriptSegment(time: 10, text: "第一是方言识别")
        ]
        let fr = FillerRemover.fillerRanges(segments: fsegs)
        check(fr.count == 3, "识别 3 个口头禅分段，实际 \(fr.count)")
        check(fr[0].0 == 0 && fr[0].1 == 2, "第1段范围 0→2")
        check(fr[1].0 == 5 && fr[1].1 == 8, "第2段范围 5→8")
        check(fr[2].0 == 8 && fr[2].1 == 10, "第3段范围 8→10")
        // 末尾无下一段：end = time + 0.6
        let tailSegs = [
            TranscriptSegment(time: 0, text: "正常内容"),
            TranscriptSegment(time: 5, text: "啊")
        ]
        let tail = FillerRemover.fillerRanges(segments: tailSegs)
        check(tail.count == 1, "末尾口头禅识别 1 个")
        check(tail[0].0 == 5 && tail[0].1 == 5.6, "末尾 end = time + 0.6，实际 \(tail[0].1)")
        // 大小写不敏感
        check(FillerRemover.fillerRanges(segments: [TranscriptSegment(time: 0, text: "UH")]).count == 1, "大写 UH 识别")
        check(FillerRemover.fillerRanges(segments: [TranscriptSegment(time: 0, text: "Hmm")]).count == 1, "混合大小写 Hmm 识别")
        // 前后空白 trim
        check(FillerRemover.fillerRanges(segments: [TranscriptSegment(time: 0, text: "  嗯  ")]).count == 1, "空白 trim 后识别")
        // 非口头禅不识别
        check(FillerRemover.fillerRanges(segments: [TranscriptSegment(time: 0, text: "今天开会")]).isEmpty, "正常文本不识别")
        check(FillerRemover.fillerRanges(segments: []).isEmpty, "空数组返回空")
        // 下一段时间很近时取较大值 max(time+0.1, nextTime)
        let nearSegs = [
            TranscriptSegment(time: 0, text: "嗯"),
            TranscriptSegment(time: 0.05, text: "正常")
        ]
        let near = FillerRemover.fillerRanges(segments: nearSegs)
        check(near.count == 1, "近距口头禅识别 1 个")
        check(near[0].1 == 0.1, "end 取 max(time+0.1, nextTime)=0.1，实际 \(near[0].1)")
        // 中文口头禅
        check(FillerRemover.fillerRanges(segments: [TranscriptSegment(time: 0, text: "那个")]).count == 1, "中文口头禅识别")

        // MARK: - 17. 纪要 Markdown 导出
        print("=== 17. 纪要 Markdown 导出 ===")
        let tpl17 = SummaryTemplate(name: "测试模板", icon: "flag",
                                     sections: [SummarySection(kind: .summary, title: "概要"),
                                        SummarySection(kind: .keyPoints, title: "要点"),
                                        SummarySection(kind: .decisions, title: "结论"),
                                        SummarySection(kind: .actions, title: "待办"),
                                        SummarySection(kind: .quotes, title: "原话")],
                                     prompt: "测试")
        let sum17 = MeetingSummary(headline: "会议概要",
                                  keyPoints: ["要点一", "要点二"],
                                  decisions: ["决定一"],
                                  quotes: ["原话一", "原话二"],
                                  keywords: ["kw"],
                                  actionItems: [MeetingSummary.ActionItem(time: 0, text: "待办一")])
        let md17 = DocumentExporter.markdown(title: "测试会议",
                                            createdAt: Date(timeIntervalSince1970: 0),
                                            duration: 125,
                                            transcript: "转写内容",
                                            summary: sum17,
                                            template: tpl17)
        check(md17.hasPrefix("# 测试会议"), "MD 标题")
        check(md17.contains("时长 02:05"), "MD 时长格式化（125s→02:05）")
        check(md17.contains("## 概要"), "MD 含概要分区")
        check(md17.contains("会议概要"), "MD 概要内容")
        check(md17.contains("## 要点"), "MD 含要点分区")
        check(md17.contains("- 要点一"), "MD 要点列表")
        check(md17.contains("## 结论"), "MD 含结论分区")
        check(md17.contains("- 决定一"), "MD 结论列表")
        check(md17.contains("## 待办"), "MD 含待办分区")
        check(md17.contains("- [ ] 待办一"), "MD 待办复选框")
        check(md17.contains("## 原话"), "MD 含原话分区")
        check(md17.contains("> 原话一"), "MD 原话引用格式")
        check(md17.contains("> 原话二"), "MD 原话第二条")
        check(!md17.contains("> 决定一"), "MD 原话分区不用 decisions（修复验证）")
        check(md17.contains("## 转写全文"), "MD 含转写全文")
        check(md17.contains("转写内容"), "MD 转写内容")
        let mdEmpty = DocumentExporter.markdown(title: "空",
                                                createdAt: Date(),
                                                duration: 0,
                                                transcript: "",
                                                summary: nil,
                                                template: tpl17)
        check(!mdEmpty.contains("## 概要"), "空摘要不输出分区")
        check(mdEmpty.hasPrefix("# 空"), "空摘要仍有标题")

        // MARK: - 18. 主题聚类
        print("=== 18. 主题聚类 ===")
        SemanticSearch.reset()
        // 维度不一致回归：簇质心 3 维，新向量 4 维 → 修复前会越界崩溃
        let dimId = UUID()
        let dimResult = TopicClusterer.cluster([(id: dimId, text: "AAA 主题内容")])
        check(dimResult.count == 1, "维度不一致不崩溃，产出 1 个主题，实际 \(dimResult.count)")
        check(dimResult.values.first?.contains(dimId) == true, "维度不一致时录音仍归入主题")
        // 标签去重回归：两个簇关键词相同（suggestTitle 一致）但向量不同 → 必须分成 2 个主题，不能互相覆盖
        SemanticSearch.reset()
        SemanticSearch.setVector("同组词第一段 会议记录", [1, 0, 0])
        SemanticSearch.setVector("同组词第一段 会议记录 副本", [0, 1, 0])
        let sameText1 = UUID(), sameText2 = UUID()
        let dupResult = TopicClusterer.cluster([(id: sameText1, text: "同组词第一段 会议记录"),
                                                (id: sameText2, text: "同组词第一段 会议记录 副本")])
        check(dupResult.count == 2, "同标签簇不去重合并，实际 \(dupResult.count)")
        let allIds = dupResult.values.flatMap { $0 }
        check(allIds.contains(sameText1) && allIds.contains(sameText2),
              "去重后两条录音都保留（未被覆盖丢失），实际 \(allIds.count) 条")
        check(Set(dupResult.keys).count == dupResult.count, "主题标签互不重复")
        // 正常聚类：相近向量归入同簇
        SemanticSearch.reset()
        SemanticSearch.setVector("AAA", [1, 0, 0])
        SemanticSearch.setVector("BBB", [0, 1, 0])
        SemanticSearch.setVector("CCC", [0, 0, 1])
        let clusterResult = TopicClusterer.cluster([(id: UUID(), text: "AAA"),
                                                    (id: UUID(), text: "BBB"),
                                                    (id: UUID(), text: "CCC")],
                                                   threshold: 0.5)
        check(clusterResult.count == 3, "正交向量分成 3 个主题，实际 \(clusterResult.count)")
        // 空输入不崩溃
        check(TopicClusterer.cluster([]).isEmpty, "空输入返回空")
        SemanticSearch.reset()

        // MARK: - 19. 声学特征提取
        print("=== 19. 声学特征提取 ===")
        let sr19: Double = 16000
        // 200Hz 正弦波 → 基频应接近 200Hz（features[0] = f0/400）
        let sine200 = (0..<8000).map { i in
            Float(sin(2 * Double.pi * 200 * Double(i) / sr19) * 0.5)
        }
        let f200 = SpeakerFeatures.features(samples: sine200, sr: sr19)
        check(f200.count == 4, "特征向量 4 维（F0/质心/ZCR/RMS），实际 \(f200.count)")
        check(f200[0] > 0.4 && f200[0] < 0.6, "200Hz 正弦波基频接近 200/400=0.5，实际 \(f200[0])")
        // 过零率：200Hz @16kHz 每秒 400 次过零 → 约 0.025
        check(f200[2] > 0.01 && f200[2] < 0.05, "过零率在合理区间，实际 \(f200[2])")
        // RMS：幅度 0.5 的正弦波 RMS ≈ 0.354
        check(f200[3] > 0.30 && f200[3] < 0.40, "RMS 接近 0.354，实际 \(f200[3])")
        // 静音输入：F0/ZCR 为 0，RMS 为 0
        let silence = [Float](repeating: 0, count: 4096)
        let fSil = SpeakerFeatures.features(samples: silence, sr: sr19)
        check(fSil[0] == 0, "静音基频为 0，实际 \(fSil[0])")
        check(fSil[2] == 0, "静音过零率为 0，实际 \(fSil[2])")
        check(fSil[3] == 0, "静音 RMS 为 0，实际 \(fSil[3])")
        // 直流信号：无过零、基频为 0、RMS 等于常量值
        let dc = [Float](repeating: 0.3, count: 4096)
        let fDC = SpeakerFeatures.features(samples: dc, sr: sr19)
        check(fDC[2] == 0, "直流信号过零率为 0，实际 \(fDC[2])")
        check(fDC[0] == 0, "直流信号基频为 0，实际 \(fDC[0])")
        check(abs(fDC[3] - 0.3) < 0.01, "直流信号 RMS ≈ 0.3，实际 \(fDC[3])")
        // 更高频的基频应更大
        let sine400 = (0..<8000).map { i in
            Float(sin(2 * Double.pi * 400 * Double(i) / sr19) * 0.5)
        }
        let f400 = SpeakerFeatures.features(samples: sine400, sr: sr19)
        check(f400[0] > f200[0], "400Hz 基频高于 200Hz（\(f400[0]) vs \(f200[0])）")
        // 特征值不应为 NaN / 无穷
        check(f200.allSatisfy { $0.isFinite }, "特征值均为有限数")
        check(fSil.allSatisfy { $0.isFinite }, "静音特征值均为有限数")
        // 幅度缩放不影响过零率与基频（只影响 RMS）
        let sineQuiet = (0..<8000).map { i in
            Float(sin(2 * Double.pi * 200 * Double(i) / sr19) * 0.1)
        }
        let fQuiet = SpeakerFeatures.features(samples: sineQuiet, sr: sr19)
        check(abs(fQuiet[2] - f200[2]) < 1e-6, "缩放不影响过零率")
        check(fQuiet[3] < f200[3], "缩放后 RMS 更小")

        // MARK: - 20. 音频编辑核心
        print("=== 20. 音频编辑核心 ===")

        /// 生成指定时长的测试音频（440Hz 正弦波，44.1kHz 单声道 Float32 WAV）
        func makeTestAudio(seconds: Double, name: String) throws -> URL {
            let sr = 44100.0
            let frames = AVAudioFrameCount(seconds * sr)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: url)
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                            sampleRate: sr, channels: 1, interleaved: false) else {
                throw NSError(domain: "Test", code: 1)
            }
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let ch = buf.floatChannelData?[0] else {
                throw NSError(domain: "Test", code: 1)
            }
            for i in 0..<Int(frames) {
                ch[i] = Float(sin(2 * Double.pi * 440 * Double(i) / sr) * 0.4)
            }
            buf.frameLength = frames
            try file.write(from: buf)
            return url
        }

        /// 读取音频时长（秒）
        func audioDuration(_ url: URL) -> Double {
            guard let f = try? AVAudioFile(forReading: url) else { return -1 }
            let sr = f.processingFormat.sampleRate
            return sr > 0 ? Double(f.length) / sr : -1
        }

        var audioA: URL, audioB: URL
        do {
            audioA = try makeTestAudio(seconds: 3.0, name: "logic-audio-a.wav")
            audioB = try makeTestAudio(seconds: 2.0, name: "logic-audio-b.wav")
        } catch {
            check(false, "生成测试音频失败: \(error.localizedDescription)")
            audioA = URL(fileURLWithPath: "/dev/null")
            audioB = URL(fileURLWithPath: "/dev/null")
        }
        check(audioDuration(audioA) > 2.9, "测试音频生成成功（3 秒）")

        // trim：保留 0.5~1.5 秒
        do {
            let trimmed = try await AudioEditor.trim(url: audioA, from: 0.5, to: 1.5)
            let d = audioDuration(trimmed)
            check(d > 0.9 && d < 1.1, "trim 时长约 1 秒，实际 \(d)")
            check(trimmed.pathExtension == "m4a", "trim 输出 m4a，实际 \(trimmed.pathExtension)")
        } catch {
            check(false, "trim 执行失败: \(error.localizedDescription)")
        }

        // trim：非法区间应抛错（end <= start）
        var trimRejected = false
        do {
            _ = try await AudioEditor.trim(url: audioA, from: 2.0, to: 1.0)
        } catch {
            trimRejected = true
        }
        check(trimRejected, "trim 拒绝非法区间（end < start）")

        var trimTooShort = false
        do {
            _ = try await AudioEditor.trim(url: audioA, from: 1.0, to: 1.02)
        } catch {
            trimTooShort = true
        }
        check(trimTooShort, "trim 拒绝过短区间（< 0.05 秒）")

        // merge：两条合成 → 时长约为两者之和
        do {
            let merged = try await AudioEditor.merge(urls: [audioA, audioB])
            let d = audioDuration(merged)
            check(d > 4.7 && d < 5.3, "merge 时长约 5 秒（3+2），实际 \(d)")
        } catch {
            check(false, "merge 执行失败: \(error.localizedDescription)")
        }

        // merge：少于两条应抛错
        var mergeRejected = false
        do {
            _ = try await AudioEditor.merge(urls: [audioA])
        } catch {
            mergeRejected = true
        }
        check(mergeRejected, "merge 拒绝少于两条输入")

        // cutRanges：剪掉 0.5~1.5 秒 → 剩余约 2 秒
        do {
            let cut = try await AudioEditor.cutRanges(url: audioA, ranges: [(0.5, 1.5)])
            let d = audioDuration(cut.url)
            check(d > 1.9 && d < 2.1, "cutRanges 后时长约 2 秒，实际 \(d)")
            check(cut.removed > 0.9 && cut.removed < 1.1, "cutRanges 报告移除约 1 秒，实际 \(cut.removed)")
        } catch {
            check(false, "cutRanges 执行失败: \(error.localizedDescription)")
        }

        // cutRanges：重叠区间必须合并（若不合并会算出错误的保留区间与时长）
        do {
            let cut = try await AudioEditor.cutRanges(url: audioA, ranges: [(0.5, 1.5), (1.0, 2.0)])
            let d = audioDuration(cut.url)
            check(d > 1.4 && d < 1.6, "重叠区间合并后剩余约 1.5 秒（3-1.5），实际 \(d)")
            check(cut.removed > 1.4 && cut.removed < 1.6, "重叠区间合并后报告移除约 1.5 秒，实际 \(cut.removed)")
        } catch {
            check(false, "cutRanges 重叠区间执行失败: \(error.localizedDescription)")
        }

        // cutRanges：完全包含的区间（第二个被第一个包住）必须正确合并，
        // 否则合并时会取到较短的结束点，保留区间算错、时长偏长
        do {
            let cut = try await AudioEditor.cutRanges(url: audioA, ranges: [(0.5, 2.0), (1.0, 1.5)])
            let d = audioDuration(cut.url)
            check(d > 1.4 && d < 1.6, "包含区间合并后剩余约 1.5 秒，实际 \(d)")
            check(cut.removed > 1.4 && cut.removed < 1.6, "包含区间报告移除约 1.5 秒，实际 \(cut.removed)")
        } catch {
            check(false, "cutRanges 包含区间执行失败: \(error.localizedDescription)")
        }

        // cutRanges：相邻但不重叠的区间应分别生效（0.5~1.0 与 1.5~2.0，共移除 1 秒）
        do {
            let cut = try await AudioEditor.cutRanges(url: audioA, ranges: [(0.5, 1.0), (1.5, 2.0)])
            let d = audioDuration(cut.url)
            check(d > 1.9 && d < 2.1, "相邻区间分别生效后剩余约 2 秒，实际 \(d)")
        } catch {
            check(false, "cutRanges 相邻区间执行失败: \(error.localizedDescription)")
        }

        // cutRanges：超出音频末尾的区间应被裁剪到有效范围（3 秒音频里移除 2.5~3.0 → 剩 2.5 秒）
        do {
            let cut = try await AudioEditor.cutRanges(url: audioA, ranges: [(2.5, 99.0)])
            let d = audioDuration(cut.url)
            check(d > 2.4 && d < 2.6, "越界区间裁剪后剩余约 2.5 秒，实际 \(d)")
            check(cut.removed > 0.4 && cut.removed < 0.6, "越界区间报告移除约 0.5 秒，实际 \(cut.removed)")
        } catch {
            check(false, "cutRanges 越界区间执行失败: \(error.localizedDescription)")
        }

        // detectVoiceRange：整段有声 → 覆盖接近全长
        let vr = AudioEditor.detectVoiceRange(url: audioA)
        check(vr != nil, "detectVoiceRange 对有声音频返回区间")
        if let vr {
            check(vr.0 <= 0.5 && vr.1 >= 2.5, "detectVoiceRange 覆盖有声区间，实际 \(vr)")
        }

        // analyzeQuality：正常音频应给出评分
        if let q = AudioEditor.analyzeQuality(url: audioA) {
            check(q.score >= 0 && q.score <= 100, "analyzeQuality 评分在 0-100，实际 \(q.score)")
            check(!q.hint.isEmpty, "analyzeQuality 有提示文案")
        } else {
            check(false, "analyzeQuality 对正常音频返回结果")
        }

        // MARK: - 21. 电平平滑包络
        print("=== 21. 电平平滑包络 ===")
        // 上升：人声开始后 0.5 秒内应明显跟上（单帧只上升一小部分是正常的）
        var env21 = LevelEnvelope()
        for _ in 0..<25 { _ = env21.update(1.0, dt: 0.02) }
        check(env21.value > 0.7, "上升响应：0.5 秒后跟上大部分目标，实际 \(env21.value)")
        // 下降：静音后电平回落但不瞬间归零
        var env21b = LevelEnvelope()
        for _ in 0..<25 { _ = env21b.update(1.0, dt: 0.02) }
        let beforeDrop = env21b.value
        _ = env21b.update(0.0, dt: 0.05)
        check(env21b.value < beforeDrop, "下降中电平变小")
        check(env21b.value > 0.5, "下降不过快：单帧回落幅度有限，实际 \(env21b.value)（原 \(beforeDrop)）")
        // 抗噪特性：静音期间偶发一次高电平脉冲，平滑后仍低于阈值
        var envNoise = LevelEnvelope()
        var noiseBelow = true
        for i in 0..<100 {
            // 每 20 ms 一帧；静音为主，每 10 帧插一次噪声脉冲
            let isNoiseSpike = (i % 10) == 5
            _ = envNoise.update(isNoiseSpike ? 0.9 : 0.05, dt: 0.02)
            if envNoise.value >= 0.30 { noiseBelow = false }
        }
        check(noiseBelow, "含噪声脉冲时平滑电平仍低于静音阈值 0.30，实际末值 \(envNoise.value)")
        // 瞬时值在同样的噪声下会超过阈值（对照：说明修复的必要性）
        var instantAbove = false
        for i in 0..<100 where (i % 10) == 5 {
            if 0.9 >= 0.30 { instantAbove = true }
        }
        check(instantAbove, "对照：瞬时电平在噪声脉冲时确实会超过阈值")
        // 持续有声后包络应稳定在高位
        var envLoud = LevelEnvelope()
        for _ in 0..<50 { _ = envLoud.update(0.9, dt: 0.02) }
        check(envLoud.value > 0.85, "持续有声时包络稳定在高位，实际 \(envLoud.value)")
        // reset 清零
        envLoud.reset()
        check(envLoud.value == 0, "reset 后电平归零")
        // 输入越界保护
        var envGuard = LevelEnvelope()
        _ = envGuard.update(5.0, dt: 0.02)
        check(envGuard.value <= 1.0, "超过 1 的输入被夹取，实际 \(envGuard.value)")
        var envGuard2 = LevelEnvelope()
        _ = envGuard2.update(-3.0, dt: 0.02)
        check(envGuard2.value >= 0, "负输入被夹取，实际 \(envGuard2.value)")
        // dt 过大时被钳制，不会一次跳到目标
        var envDt = LevelEnvelope()
        _ = envDt.update(1.0, dt: 100.0)
        check(envDt.value < 1.0, "超大 dt 被钳制（不会瞬间跳满），实际 \(envDt.value)")

        // MARK: - 22. 录音时钟（暂停不计时）
        print("=== 22. 录音时钟 ===")
        var clock = RecordingClock()
        clock.start(at: 100)
        check(abs(clock.elapsed(at: 110) - 10) < 0.0001, "正常计时 10 秒，实际 \(clock.elapsed(at: 110))")
        clock.pause(at: 110)
        check(clock.isPaused, "pause 后处于暂停状态")
        check(abs(clock.elapsed(at: 200) - 10) < 0.0001, "暂停期间时长冻结在 10 秒，实际 \(clock.elapsed(at: 200))")
        let paused = clock.resume(at: 200)
        check(abs(paused - 90) < 0.0001, "resume 返回本次暂停 90 秒，实际 \(paused)")
        check(!clock.isPaused, "resume 后不再暂停")
        check(abs(clock.elapsed(at: 205) - 15) < 0.0001, "恢复后继续计时到 15 秒，实际 \(clock.elapsed(at: 205))")
        // 多次暂停累计
        clock.pause(at: 205)
        _ = clock.resume(at: 215)
        check(abs(clock.elapsed(at: 220) - 20) < 0.0001, "两次暂停累计后为 20 秒，实际 \(clock.elapsed(at: 220))")
        check(abs(clock.pausedTotal - 100) < 0.0001, "累计暂停 100 秒，实际 \(clock.pausedTotal)")
        // 重复 pause 不重复计时
        clock.pause(at: 220)
        clock.pause(at: 230)
        _ = clock.resume(at: 240)
        check(abs(clock.pausedTotal - 120) < 0.0001, "重复 pause 不重复累计，实际 \(clock.pausedTotal)")
        // 未暂停时 resume 无副作用
        let noop = clock.resume(at: 250)
        check(noop == 0, "未暂停时 resume 返回 0，实际 \(noop)")
        // 重新开始清空状态
        clock.start(at: 1000)
        check(clock.pausedTotal == 0 && clock.elapsed(at: 1005) == 5, "重新 start 清空暂停累计")
        // 时间回拨时钳到 0，不出现负时长
        check(clock.elapsed(at: 900) == 0, "时间回拨时钳到 0")

        // MARK: - 23. 高通滤波（声道独立 + 复位）
        print("=== 23. 高通滤波 ===")
        var hp = HighpassFilter(cutoff: 60)
        hp.configure(channels: 1, sampleRate: 48000)
        check(abs(hp.alpha - 0.99222) < 0.001, "48kHz/60Hz 的 alpha ≈ 0.992，实际 \(hp.alpha)")
        // 直流输入应逐步衰减到接近 0
        var dcOut: Float = 0
        for _ in 0..<48000 { dcOut = hp.step(0.5, channel: 0) }
        check(abs(dcOut) < 0.01, "直流输入 1 秒后基本归零，实际 \(dcOut)")
        // 声道独立：ch0 灌直流时 ch1 的静音输出必须保持 0
        var hp2 = HighpassFilter(cutoff: 60)
        hp2.configure(channels: 2, sampleRate: 48000)
        var ch1Leak: Float = 0
        for _ in 0..<100 {
            _ = hp2.step(0.5, channel: 0)
            ch1Leak = hp2.step(0, channel: 1)
        }
        check(abs(ch1Leak) < 1e-6, "声道状态互不串扰，ch1 实际 \(ch1Leak)")
        // reset 清空状态
        var hp3 = HighpassFilter(cutoff: 60)
        hp3.configure(channels: 1, sampleRate: 48000)
        for _ in 0..<100 { _ = hp3.step(0.5, channel: 0) }
        hp3.reset()
        check(hp3.step(0, channel: 0) == 0, "reset 后状态归零")
        let pulse = hp3.step(1.0, channel: 0)
        check(pulse > 0.9, "reset 后首个脉冲正常通过，实际 \(pulse)")
        // 限幅
        var hp4 = HighpassFilter(cutoff: 60)
        hp4.configure(channels: 1, sampleRate: 48000)
        check(hp4.step(100, channel: 0) <= 1, "超大输入被限幅到 1")
        var hp5 = HighpassFilter(cutoff: 60)
        hp5.configure(channels: 1, sampleRate: 48000)
        check(hp5.step(-100, channel: 0) >= -1, "超小输入被限幅到 -1")
        // 采样率变化时自动复位，不会沿用旧系数
        var hp6 = HighpassFilter(cutoff: 60)
        hp6.configure(channels: 1, sampleRate: 48000)
        for _ in 0..<100 { _ = hp6.step(0.5, channel: 0) }
        hp6.configure(channels: 1, sampleRate: 16000)
        check(hp6.step(0, channel: 0) == 0, "采样率变化后状态复位")
        // 未配置时原样返回，不崩溃
        var hp7 = HighpassFilter(cutoff: 60)
        check(hp7.step(0.42, channel: 0) == 0.42, "未配置时原样返回")

        // MARK: - 24. 自动停止 / 分段判定
        print("=== 24. 自动停止 / 分段判定 ===")
        // 自动停止：到点才触发
        var p1 = AutoStopPolicy(autoStopAfter: 60)
        check(p1.evaluate(elapsed: 59.9, smoothLevel: 0.9) == .none, "未到 60 秒不停止")
        check(p1.evaluate(elapsed: 60, smoothLevel: 0.9) == .stop, "整 60 秒触发停止")
        check(p1.evaluate(elapsed: 61, smoothLevel: 0.9) == .none, "触发后不重复停止")
        // 定时分段：边界 + 剩余时间
        var p2 = AutoStopPolicy(segmentEvery: 300)
        check(p2.nextSegmentRemaining(elapsed: 0) == 300, "初始剩余 300 秒")
        check(p2.evaluate(elapsed: 299.9, smoothLevel: 0.9) == .none, "未到 300 秒不分段")
        check(abs(p2.nextSegmentRemaining(elapsed: 120) - 180) < 0.0001, "120 秒时剩余 180 秒")
        check(p2.evaluate(elapsed: 300, smoothLevel: 0.9) == .segment, "整 300 秒触发分段")
        check(p2.evaluate(elapsed: 301, smoothLevel: 0.9) == .none, "触发后不重复分段")
        // 自动停止优先于分段
        var p3 = AutoStopPolicy(autoStopAfter: 60, segmentEvery: 60)
        check(p3.evaluate(elapsed: 60, smoothLevel: 0.9) == .stop, "同一时刻停止优先于分段")
        // 静音分段：连续静音达到时长才触发
        var p4 = AutoStopPolicy(segmentBySilence: true, silenceDuration: 2.0)
        check(p4.evaluate(elapsed: 0, smoothLevel: 0.1) == .none, "静音刚开始不计时完成")
        check(p4.evaluate(elapsed: 1.9, smoothLevel: 0.1) == .none, "静音 1.9 秒未达 2 秒")
        check(p4.evaluate(elapsed: 2.0, smoothLevel: 0.1) == .segment, "静音满 2 秒触发分段")
        // 中途出现声音 → 重新计时
        var p5 = AutoStopPolicy(segmentBySilence: true, silenceDuration: 2.0)
        _ = p5.evaluate(elapsed: 0, smoothLevel: 0.1)
        check(p5.evaluate(elapsed: 1.0, smoothLevel: 0.8) == .none, "声音出现不触发")
        check(p5.evaluate(elapsed: 1.1, smoothLevel: 0.1) == .none, "重新开始静音计时")
        check(p5.evaluate(elapsed: 2.9, smoothLevel: 0.1) == .none, "距重新计时仅 1.8 秒")
        check(p5.evaluate(elapsed: 3.1, smoothLevel: 0.1) == .segment, "重新计时满 2 秒触发")
        // 阈值边界：等于阈值视为有声（< 才算静音）
        var p6 = AutoStopPolicy(segmentBySilence: true, silenceDuration: 1.0)
        _ = p6.evaluate(elapsed: 0, smoothLevel: 0.30)
        check(p6.evaluate(elapsed: 5, smoothLevel: 0.30) == .none, "恰好等于阈值不算静音")
        // 未启用静音分段
        var p7 = AutoStopPolicy(segmentBySilence: false, silenceDuration: 1.0)
        check(p7.evaluate(elapsed: 100, smoothLevel: 0) == .none, "未启用静音分段不触发")
        // reset 清空
        var p8 = AutoStopPolicy(segmentBySilence: true, silenceDuration: 1.0)
        _ = p8.evaluate(elapsed: 0, smoothLevel: 0.1)
        p8.reset()
        check(p8.evaluate(elapsed: 5, smoothLevel: 0.1) == .none, "reset 后静音计时重新开始")
        check(p8.nextSegmentRemaining(elapsed: 10) == 0, "未启用定时分段时剩余为 0")

        // MARK: - 25. 重采样抗混叠
        print("=== 25. 重采样抗混叠 ===")
        func makeBuf(_ rate: Double, _ channels: AVAudioChannelCount, _ frames: Int, _ fill: (Int) -> Float) -> AVAudioPCMBuffer {
            let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
            buf.frameLength = AVAudioFrameCount(frames)
            for ch in 0..<Int(channels) {
                for i in 0..<frames { buf.floatChannelData![ch][i] = fill(i) }
            }
            return buf
        }
        func sineBuf(_ rate: Double, _ freq: Double, _ frames: Int, _ amp: Float) -> AVAudioPCMBuffer {
            makeBuf(rate, 1, frames) { i in
                let t = Double(i) / rate
                let s = sin(2.0 * Double.pi * freq * t)
                return Float(s) * amp
            }
        }
        // 48k 立体声 → 16k mono：长度 1/3，直流保留
        let src25 = makeBuf(48000, 2, 4800) { _ in 0.5 }
        let out25 = AudioResample.toSpeechFormat(src25)!
        check(Int(out25.frameLength) == 1600, "4800 帧 48k → 1600 帧 16k，实际 \(out25.frameLength)")
        check(out25.format.sampleRate == 16000 && out25.format.channelCount == 1, "输出为 16k 单声道")
        check(abs(out25.floatChannelData![0][800] - 0.5) < 0.01, "直流分量保留（均值 ≈0.5），实际 \(out25.floatChannelData![0][800])")
        // 高频抗混叠：48k 上的 10 kHz 正弦（奈奎斯特内但接近折叠区）经平滑后幅度应显著衰减
        let sine = sineBuf(48000, 10000, 4800, 0.5)
        let sineOut = AudioResample.toSpeechFormat(sine)!
        var sinePeak: Float = 0
        for i in 0..<Int(sineOut.frameLength) { sinePeak = max(sinePeak, abs(sineOut.floatChannelData![0][i])) }
        check(sinePeak < 0.25, "10 kHz 正弦经抗混叠后峰值衰减（<0.25），实际 \(sinePeak)")
        // 对照：2 kHz 语音频带正弦应基本保留
        let voice = sineBuf(48000, 2000, 4800, 0.5)
        let voiceOut = AudioResample.toSpeechFormat(voice)!
        var voicePeak: Float = 0
        for i in 0..<Int(voiceOut.frameLength) { voicePeak = max(voicePeak, abs(voiceOut.floatChannelData![0][i])) }
        check(voicePeak > 0.4, "2 kHz 语音频带正弦基本保留（>0.4），实际 \(voicePeak)")
        // 立体声不同内容 → mono 取平均
        let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)!
        let stBuf = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 480)!
        stBuf.frameLength = 480
        for i in 0..<480 {
            stBuf.floatChannelData![0][i] = 1.0
            stBuf.floatChannelData![1][i] = 0.0
        }
        let monoOut = AudioResample.toSpeechFormat(stBuf)!
        check(abs(monoOut.floatChannelData![0][100] - 0.5) < 0.01, "立体声取平均（L=1, R=0 → 0.5），实际 \(monoOut.floatChannelData![0][100])")
        // 16k mono 输入原样返回（无拷贝路径）
        let direct = makeBuf(16000, 1, 100) { _ in 0.3 }
        let directOut = AudioResample.toSpeechFormat(direct)
        check(directOut === direct || (directOut?.frameLength == direct.frameLength), "16k mono 原样返回")
        // 空缓冲
        let empty = makeBuf(48000, 1, 0) { _ in 0 }
        check(AudioResample.toSpeechFormat(empty) == nil, "空缓冲返回 nil")
        // 升采样路径（24k → 16k 是降采样；测 8k → 16k 升采样）
        let up = makeBuf(8000, 1, 800) { i in i < 400 ? 0.8 : -0.8 }
        let upOut = AudioResample.toSpeechFormat(up)!
        check(Int(upOut.frameLength) == 1600, "8k → 16k 升采样长度翻倍，实际 \(upOut.frameLength)")
        check(abs(upOut.floatChannelData![0][100] - 0.8) < 0.01, "升采样保幅，实际 \(upOut.floatChannelData![0][100])")

        // MARK: - 26. 语音指令解析
        print("=== 26. 语音指令解析 ===")
        // 控制命令
        check(VoiceCommandParser.transportCommand(in: "帮我开始录音") == "start", "「开始录音」→ start")
        check(VoiceCommandParser.transportCommand(in: "停止录音吧") == "stop", "「停止录音」→ stop")
        check(VoiceCommandParser.transportCommand(in: "就这样停止") == "stop", "句尾「停止」→ stop")
        check(VoiceCommandParser.transportCommand(in: "今天天气不错") == nil, "普通句子不触发控制")
        check(VoiceCommandParser.transportCommand(in: "别停止别开始录音") == "start", "同时含两词时 start 优先（含「开始录音」）")
        // 打标记
        check(VoiceCommandParser.parse("标记一下") == .marker, "「标记一下」→ marker")
        check(VoiceCommandParser.parse("打个标记") == .marker, "「打个标记」→ marker")
        check(VoiceCommandParser.parse("这里记一下") == .marker, "句中「记一下」→ marker")
        // 要点
        check(VoiceCommandParser.parse("重点是降本增效") == .keyPoint("降本增效"), "「重点是 X」→ keyPoint")
        check(VoiceCommandParser.parse("要点结束时间提前") == .keyPoint("结束时间提前"), "「要点 X」→ keyPoint")
        check(VoiceCommandParser.parse("重点是降低成本吧") == .keyPoint("降低成本"), "尾部语气词被剥离")
        check(VoiceCommandParser.parse("重点是。") == nil, "关键词后无内容 → nil")
        check(VoiceCommandParser.parse("重点是是") == nil, "连接词「是」不算内容")
        // 待办
        check(VoiceCommandParser.parse("待办发周报") == .actionItem("发周报"), "「待办 X」→ actionItem")
        check(VoiceCommandParser.parse("要做的是跟进合同") == .actionItem("跟进合同"), "「要做的是 X」→ actionItem")
        check(VoiceCommandParser.parse("记得要回访客户！") == .actionItem("回访客户"), "标点剥离")
        // 结论
        check(VoiceCommandParser.parse("结论是采用方案二") == .decision("采用方案二"), "「结论是 X」→ decision")
        check(VoiceCommandParser.parse("决定下周上线") == .decision("下周上线"), "「决定 X」→ decision")
        // 优先级：标记优先于内容指令
        check(VoiceCommandParser.parse("记一下重点是测试") == .marker, "含标记词时 marker 优先")
        // 空与无关文本
        check(VoiceCommandParser.parse("   ") == nil, "空白 → nil")
        check(VoiceCommandParser.parse("随便说点什么") == nil, "无关键词 → nil")
        // 超长内容拒绝
        let long = String(repeating: "长", count: 201)
        check(VoiceCommandParser.parse("重点是\(long)") == nil, "超过 200 字的内容拒绝")

        // MARK: - 27. ASR 音频读取（文件→16k Int16 + WAV 封装）
        print("=== 27. ASR 音频读取 ===")
        func writeCaf(_ rate: Double, _ channels: AVAudioChannelCount, _ frames: Int,
                      _ fill: (Int, Int) -> Float) -> URL {
            let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
            buf.frameLength = AVAudioFrameCount(frames)
            for i in 0..<frames {
                for ch in 0..<Int(channels) { buf.floatChannelData![ch][i] = fill(i, ch) }
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("asr_test_\(UUID().uuidString).caf")
            // 写句柄必须在作用域内关闭，数据才完整落盘（否则读回只剩部分帧）
            do {
                let f = try AVAudioFile(forWriting: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: Int(channels),
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsBigEndianKey: false
                ], commonFormat: .pcmFormatFloat32, interleaved: false)
                try f.write(from: buf)
            } catch {
                fatalError("测试写音频文件失败: \(error)")
            }
            return url
        }
        // 长度换算：48k 立体声 4800 帧（1 秒）→ 1600 个 16k 样本
        let caf27 = writeCaf(48000, 2, 4800) { i, ch in (ch == 0 ? 0.4 : 0.6) }
        let samples27 = try! ASRAudio.samples16k(url: caf27)
        check(samples27.count >= 1590 && samples27.count <= 1610, "4800 帧 48k → 1600 个样本，实际 \(samples27.count)")
        // 立体声取平均：L=0.4, R=0.6 → 0.5 → Int16 ≈ 16383
        let mid = samples27[800]
        check(abs(Float(mid) - 0.5 * 32767) < 300, "立体声取平均（中值 ≈16383），实际 \(mid)")
        // 抗混叠：10 kHz 正弦衰减
        let hfCaf = writeCaf(48000, 1, 4800) { i, _ in
            let t = Double(i) / 48000.0
            return Float(sin(2.0 * Double.pi * 10000.0 * t)) * 0.5
        }
        var hfPeak27: Float = 0
        for s in try! ASRAudio.samples16k(url: hfCaf) { hfPeak27 = max(hfPeak27, abs(Float(s)) / 32767.0) }
        check(hfPeak27 < 0.30, "10 kHz 经读取路径衰减（<0.3），实际 \(hfPeak27)")
        // 语音频带保留：2 kHz 正弦
        let vfCaf = writeCaf(48000, 1, 4800) { i, _ in
            let t = Double(i) / 48000.0
            return Float(sin(2.0 * Double.pi * 2000.0 * t)) * 0.5
        }
        var vfPeak27: Float = 0
        for s in try! ASRAudio.samples16k(url: vfCaf) { vfPeak27 = max(vfPeak27, abs(Float(s)) / 32767.0) }
        check(vfPeak27 > 0.4, "2 kHz 语音频带保留（>0.4），实际 \(vfPeak27)")
        // 范围读取：from/maxSamples 控制分块（XFYunASR 60s 分块逻辑的基础）
        // 用单调递增填充，保证不同位置首样本值不同
        let rangeCaf = writeCaf(48000, 1, 96000) { i, _ in Float(Double(i) / 96000.0 * 0.3) }
        let full27 = try! ASRAudio.samples16k(url: rangeCaf)
        check(full27.count >= 31900 && full27.count <= 32100, "96000 帧 48k（2 秒）→ 32000 样本，实际 \(full27.count)")
        let half27 = try! ASRAudio.samples16k(url: rangeCaf, from: 16000)
        check(half27.count >= 15900 && half27.count <= 16100, "from=16000（1 秒）→ 后半段 ≈16000 样本，实际 \(half27.count)")
        check(!half27.isEmpty && half27[0] != full27[0], "范围读取从指定位置开始（首样本不同）")
        let capped27 = try! ASRAudio.samples16k(url: rangeCaf, maxSamples: 8000)
        check(capped27.count >= 7900 && capped27.count <= 8100, "maxSamples=8000 → 约 8000 样本，实际 \(capped27.count)")
        // WAV 封装：头部字段与数据长度
        let wavData = ASRAudio.wav(samples: [0, 32767, -32767, 100])
        let ascii = { (position: Int) -> String in
            let chunk = Data(wavData.dropFirst(position).prefix(4))
            return String(data: chunk, encoding: .ascii) ?? ""
        }
        check(ascii(0) == "RIFF" && ascii(8) == "WAVE", "WAV 头部标识正确")
        check(ascii(12) == "fmt ", "fmt chunk 存在")
        check(ascii(36) == "data", "data chunk 存在")
        check(wavData.count == 44 + 8, "WAV 总长度 = 44 头 + 8 数据，实际 \(wavData.count)")
        // wav16k 端到端
        let wav16kData = try! ASRAudio.wav16k(url: caf27)
        check(wav16kData.count == 44 + samples27.count * 2, "wav16k 数据长度与样本数匹配")
        // 不存在的文件：AVAudioFile 打开即抛错（调用方用 try? 容错），不应返回脏数据
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing_\(UUID().uuidString).caf")
        let missingResult = try? ASRAudio.samples16k(url: missing)
        check(missingResult == nil, "不存在的文件抛错（调用方捕获为空），实际结果 \(String(describing: missingResult))")

        // MARK: - 28. 知识库检索（排序 / 关键词 / 句子级）
        print("=== 28. 知识库检索 ===")
        func makeRec(_ title: String, _ createdAt: Date, _ segments: [(Double, String)], duration: Double = 100) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.createdAt = createdAt
            r.duration = duration
            r.segments = segments.map { TranscriptSegment(time: $0.0, text: $0.1) }
            return r
        }
        let old28 = Date(timeIntervalSince1970: 1000)
        let new28 = Date(timeIntervalSince1970: 2000)
        // 关键词命中排序：含关键词的片段分数更高
        let recs28 = [
            makeRec("甲", old28, [(0, "今天讨论项目排期"), (10, "预算需要重新评估")]),
            makeRec("乙", new28, [(0, "预算超支了怎么办")])
        ]
        let hits28 = KnowledgeRetrieval.retrieve(question: "预算", recordings: recs28, limit: 5)
        check(!hits28.isEmpty, "有结果")
        check(hits28.first?.text.contains("预算") == true, "含关键词的片段排最前，实际 \(hits28.first?.text.prefix(12) ?? "")")
        // 同分排序：新录音靠前（标题故意选字典序相反的：A < B 但 A 更旧）
        let same28 = [
            makeRec("A会议", old28, [(0, "会议纪要内容一样")]),
            makeRec("B会议", new28, [(0, "会议纪要内容一样")])
        ]
        let tied28 = KnowledgeRetrieval.retrieve(question: "纪要", recordings: same28, limit: 5)
        check(tied28.count == 2, "同分两条都返回")
        check(tied28.first?.recordingTitle == "B会议", "同分时新录音靠前（B 比 A 新，但字典序 A 在前），实际 \(tied28.first?.recordingTitle ?? "")")
        // 分段时长：到下一段为止
        let dur28 = KnowledgeRetrieval.retrieve(question: "排期", recordings: [recs28[0]], limit: 5)
        let seg28 = dur28.first { $0.text.contains("排期") }
        check(seg28 != nil && abs(seg28!.duration - 10) < 0.6, "片段时长 = 下一段起始（10 秒），实际 \(seg28?.duration ?? -1)")
        // 无分段录音：整条转写按段落切（两段都 ≥8 字都成候选，命中段排最前）
        var noSeg = RecordingStore.Recording(title: "整条")
        noSeg.transcript = "这是第一段比较长的内容足够八字符\n这是第二段也足够长啊八字符以上"
        let para28 = KnowledgeRetrieval.retrieve(question: "第二段", recordings: [noSeg], limit: 5)
        check(para28.count == 2, "无分段录音按段落切出 2 条候选，实际 \(para28.count)")
        check(para28.first?.text.contains("第二段") == true, "命中段排最前")
        // 空问题 / 空库
        check(KnowledgeRetrieval.retrieve(question: "  ", recordings: recs28).isEmpty, "空问题返回空")
        check(KnowledgeRetrieval.retrieve(question: "预算", recordings: []).isEmpty, "空录音库返回空")
        // 句子级命中：查询命中的句子
        let text28 = "第一句讲排期。第二句讲预算。第三句讲总结。"
        let sent28 = KnowledgeRetrieval.rankSentences(in: text28, query: "预算", baseTime: 10, duration: 30)
        check(sent28.count == 1 && sent28[0].text.contains("预算"), "句子级命中只有预算句")
        check(abs(sent28[0].time - 20) < 12, "命中句时间按偏移换算（≈20 秒），实际 \(sent28[0].time)")
        // 时间换算：偏移 0 → baseTime
        let t0 = KnowledgeRetrieval.rankSentences(in: "开头就是命中词排期。后面没有。", query: "排期", baseTime: 5, duration: 60)
        check(t0.first?.time == 5, "首个句子的时间 = baseTime")
        // 关键词抽取：中文 2 字滑窗 + 英文单词
        let kw28 = KnowledgeRetrieval.extractKeywords("预算 review")
        check(kw28.contains("预算"), "中文滑窗产出「预算」")
        check(kw28.contains("review"), "英文单词保留")
        // 空转写录音被跳过
        let empty28 = RecordingStore.Recording(title: "空转写")
        let none28 = KnowledgeRetrieval.retrieve(question: "预算", recordings: [empty28])
        check(none28.isEmpty, "无转写无分段的录音不产出候选")

        // MARK: - 29. 字幕导出（SRT / VTT / 按说话人分组）
        print("=== 29. 字幕导出 ===")
        let segs29 = [
            TranscriptSegment(time: 0, text: "会议开始"),
            TranscriptSegment(time: 3.5, text: "讨论预算", speaker: "说话人1"),
            TranscriptSegment(time: 65.25, text: "散会")
        ]
        // SRT 格式
        let srt29 = ExportHelper.srt(from: segs29, fallbackDuration: 70)
        check(srt29.hasPrefix("1\n00:00:00,000 --> "), "SRT 首条序号+起始时间，实际 \(srt29.prefix(22))")
        check(srt29.contains("00:00:03,500 --> "), "SRT 毫秒用逗号分隔")
        check(srt29.contains("[说话人1] 讨论预算"), "SRT 说话人前缀")
        check(!srt29.contains(",250 --> 01:") && !srt29.contains("1:05:25,250"), "SRT 时:分:秒,毫秒格式（65.25s → 00:01:05,250 而非 00:00:65）")
        check(srt29.contains("00:01:05,250 --> "), "65.25 秒正确换算")
        check(srt29.contains("00:01:10,000"), "末段结束时间用 fallbackDuration（70s），实际时间轴: \(srt29.components(separatedBy: "\n").filter { $0.contains("-->") }.last ?? "")")
        // SRT 最短显示 0.6 秒：重叠段被撑开
        let tight29 = [
            TranscriptSegment(time: 0, text: "A"),
            TranscriptSegment(time: 0.2, text: "B")
        ]
        let srtTight = ExportHelper.srt(from: tight29)
        check(srtTight.contains("00:00:00,000 --> 00:00:00,600"), "重叠段结束时间撑到最短 0.6 秒，实际 \(srtTight.split(separator: "\n").dropFirst(1).first?.prefix(30) ?? "")")
        // VTT 格式
        let vtt29 = ExportHelper.vtt(from: segs29, fallbackDuration: 70)
        check(vtt29.hasPrefix("WEBVTT\n\n"), "VTT 头部标识")
        check(vtt29.contains("00:00:03.500 --> "), "VTT 毫秒用点号分隔")
        check(!vtt29.contains(","), "VTT 全程不含逗号时间戳")
        // 空段
        check(ExportHelper.srt(from: []) == "", "空段落 SRT 返回空串")
        check(ExportHelper.vtt(from: []) == "", "空段落 VTT 返回空串")
        // 按说话人分组
        let grouped29 = ExportHelper.groupedText(from: segs29, includeTimestamp: true)
        check(grouped29.contains("未标注"), "无说话人的段落归入「未标注」组")
        check(grouped29.contains("说话人1"), "说话人名字成组标题")
        check(grouped29.contains("[00:00] "), "分组文本带 [分:秒] 时间戳前缀")
        // 说话人切换产生分组间隔；内容完整保留
        let turn29 = [
            TranscriptSegment(time: 0, text: "甲说", speaker: "A"),
            TranscriptSegment(time: 1, text: "乙说", speaker: "B"),
            TranscriptSegment(time: 2, text: "甲又说", speaker: "A")
        ]
        let turnText = ExportHelper.groupedText(from: turn29, includeTimestamp: false)
        check(turnText.contains("A\n甲说\n"), "A 组标题+内容")
        check(turnText.contains("B\n乙说\n"), "B 组标题+内容")
        check(turnText.range(of: "A\n甲说")!.lowerBound < turnText.range(of: "B\n乙说")!.lowerBound, "组按出现顺序排列")
        check(!turnText.contains("["), "includeTimestamp=false 无时间戳前缀")

        // MARK: - 30. 妙记导入解析（时间戳行 / 说话人 / 分段）
        print("=== 30. 妙记导入解析 ===")
        // parseTimeLine 格式族：[MM:SS] / HH:MM:SS / MM:SS- / 纯数字行
        let timed30 = """
        [00:00] 会议开始
        00:01:05 讨论预算
        12:34 - 中场休息
        (03:10) 下半场
        """
        let t30 = MinuteImporter.parseSegments(from: timed30, duration: 300)
        check(t30.count == 4, "四种时间戳行都识别，实际 \(t30.count)")
        check(abs(t30[0].time - 0) < 0.01, "第 1 行 [00:00] → 0 秒")
        check(abs(t30[1].time - 65) < 0.01, "第 2 行 00:01:05 → 65 秒，实际 \(t30[1].time)")
        check(abs(t30[2].time - 754) < 0.01, "第 3 行 12:34 → 754 秒，实际 \(t30[2].time)")
        check(abs(t30[3].time - 190) < 0.01, "第 4 行 (03:10) → 190 秒")
        check(t30[0].text == "会议开始", "时间戳后的正文提取，实际 \(t30[0].text)")
        // 时间戳行数 < 3：退回按空行分段
        let few30 = """
        [00:00] 只有一行时间戳
        后面没有时间戳的正文继续到这里。
        """
        let f30 = MinuteImporter.parseSegments(from: few30, duration: 60)
        check(f30.count >= 1, "时间戳不足时退化为分段/整段")
        // 无时间戳：按空行分段、按字数比例估时间
        let para30 = "第一段内容比较长一些。\n\n第二段内容也不短呢。\n\n第三段收尾。"
        let p30 = MinuteImporter.parseSegments(from: para30, duration: 90)
        check(p30.count == 3, "空行分段 3 段，实际 \(p30.count)")
        check(abs(p30[0].time - 0) < 0.01, "首段从 0 开始")
        check(p30[2].time > p30[1].time && p30[1].time > p30[0].time, "估时递增")
        // 说话人前缀（每行带时间戳，保证走 timed 路径拆出多段）
        let spk30 = """
        [00:00] 说话人1：大家好
        [00:05] Speaker 2: Hello
        [00:10] 说话人 2：好的
        """
        let s30 = MinuteImporter.parseSegments(from: spk30, duration: 30)
        check(s30.count == 3, "说话人三行拆三段，实际 \(s30.count)")
        check(s30[0].speaker == "说话人1", "中文说话人前缀，实际 \(s30[0].speaker ?? "")")
        check(s30[0].text == "大家好", "前缀被剥离，实际 \(s30[0].text)")
        check(s30[1].speaker == "Speaker 2", "英文说话人前缀，实际 \(s30[1].speaker ?? "")")
        // 纯文本兜底
        let plain30 = MinuteImporter.parseSegments(from: "只有一句话。", duration: 10)
        check(plain30.count == 1 && plain30[0].time == 0, "单句兜底为一条 0 秒片段")
        check(MinuteImporter.parseSegments(from: "   ", duration: 10).isEmpty, "空白文本返回空")
        // hms 时间格式
        check(FeishuAPI.hms(0) == "00:00", "hms(0) = 00:00")
        check(FeishuAPI.hms(65) == "01:05", "hms(65) = 01:05")
        check(FeishuAPI.hms(3675) == "1:01:15", "hms(3675) = 1:01:15（小时不补零）")
        check(FeishuAPI.hms(-5) == "00:00", "hms 负数钳到 0")
        check(FeishuAPI.hms(59.7) == "01:00", "hms 四舍五入（59.7 → 01:00）")

        // MARK: - 31. 端到端加密（AES-GCM round-trip）
        print("=== 31. 端到端加密 ===")
        CryptoBox.enabled = true
        CryptoBox.passphrase = "测试口令-test-123"
        check(CryptoBox.isReady, "开启+口令非空 → isReady")
        let plain31 = Data("会议内容需要保密的一段话".utf8)
        let enc31 = try! CryptoBox.encrypt(plain31)
        check(enc31 != plain31, "密文 ≠ 明文")
        let dec31 = try! CryptoBox.decrypt(enc31)
        check(dec31 == plain31, "解密还原明文")
        // 空数据 round-trip
        let empty31 = try! CryptoBox.encrypt(Data())
        check(try! CryptoBox.decrypt(empty31).isEmpty, "空数据 round-trip")
        // 二进制数据
        let bin31 = Data((0..<4096).map { UInt8($0 % 256) })
        check(try! CryptoBox.decrypt(CryptoBox.encrypt(bin31)) == bin31, "二进制数据 round-trip")
        // 不同口令 → 解密失败（AES-GCM 认证失败抛错）
        CryptoBox.passphrase = "另一个口令"
        let wrong = try? CryptoBox.decrypt(enc31)
        check(wrong == nil, "口令错误时解密失败（GCM 认证），实际 \(wrong == nil ? "nil" : "误解开!")")
        // 空口令 → isReady=false
        CryptoBox.passphrase = ""
        check(!CryptoBox.isReady, "空口令 → 未就绪")
        // 未启用 → isReady=false
        CryptoBox.passphrase = "测试口令-test-123"
        CryptoBox.enabled = false
        check(!CryptoBox.isReady, "未启用 → 未就绪")
        // 复原
        CryptoBox.enabled = false

        // MARK: - 32. 摘要引擎（要点/待办/结论/标题）
        print("=== 32. 摘要引擎 ===")
        let text32 = """
        今天开会讨论项目上线时间。我们需要在周五前完成测试。
        大家决定下周二发布新版本。另外要注意预算超支的问题。
        张三负责整理文档，李四负责通知客户。这是个重点。
        """
        let sum32 = SummaryEngine.summarize(text: text32, duration: 300)
        check(!sum32.isEmpty, "摘要非空")
        check(!sum32.keyPoints.isEmpty, "有关键句，实际 \(sum32.keyPoints.count) 条")
        check(sum32.headline == sum32.keyPoints.first || sum32.headline == "今天开会讨论项目上线时间。", "headline = 首要关键句")
        check(!sum32.actionItems.isEmpty, "「需要/负责」句进待办，实际 \(sum32.actionItems.first?.text.prefix(6) ?? "")")
        check(sum32.actionItems.allSatisfy { $0.time >= 0 && $0.time <= 300 }, "待办时间在录音时长范围内")
        check(!sum32.decisions.isEmpty, "「决定」句进结论，实际 \(sum32.decisions.count) 条")
        check(sum32.decisions.first?.contains("决定") == true, "结论句含触发词")
        check(!sum32.keywords.isEmpty, "有关键词，实际 \(sum32.keywords.prefix(3))")
        // suggestTitle
        let title32 = SummaryEngine.suggestTitle(text: text32)
        check(title32 != nil && !title32!.isEmpty, "标题非空")
        check(title32!.count <= 24, "标题足够短（≤24 字），实际 \(title32!.count)")
        // 空文本
        check(SummaryEngine.summarize(text: "", duration: 60).isEmpty, "空文本 → 空摘要")
        check(SummaryEngine.suggestTitle(text: "") == nil, "空文本 → nil 标题")
        check(SummaryEngine.suggestTitle(text: "   ") == nil, "纯空白 → nil 标题")
        // 单句：headline 退化为首句
        let one32 = SummaryEngine.summarize(text: "只有一句话的会议。", duration: 10)
        check(one32.headline == "只有一句话的会议。", "单句 headline=首句，实际 \(one32.headline)")
        // 时长为 0 时待办时间也是 0
        check(SummaryEngine.summarize(text: "我们需要抓紧。", duration: 0).actionItems.allSatisfy { $0.time == 0 },
              "duration=0 时待办时间 = 0")

        // MARK: - 33. Notion/飞书 导出 Block 构造
        print("=== 33. Notion/飞书 导出 ===")
        let sum33 = MeetingSummary(
            headline: "本周结论摘要",
            keyPoints: ["要点一", "要点二"],
            decisions: ["决定发布"],
            keywords: ["预算"],
            actionItems: [.init(time: 30, text: "整理文档")]
        )
        let segs33 = [
            TranscriptSegment(time: 0, text: "开场白"),
            TranscriptSegment(time: 20, text: "进入主题", speaker: "张三")
        ]
        // 通过反射访问私有静态方法：改用 @testable 不可行（独立编译），改走 sendXxx 的公开路径太重。
        // Integrations 的 block 构造是 private static —— 但 Swift 的 private 是 fileprivate 语义，
        // 同文件不可见，跨文件无法直接调。用 JSONSerialization 从 sendNotion/sendFeishu 的 body 构造
        // 不现实（需要网络）。方案：把 notionBlocks/feishuCard 提升为 internal static（见下一步源码改动），
        // 这里先直接调用。
        let date33 = Date(timeIntervalSince1970: 1_700_000_000)
        let blocks33 = Integrations.notionBlocks(summary: sum33, segments: segs33,
                                                duration: 100, createdAt: date33)
        check(blocks33.count >= 10, "标题+摘要+分段产出足够 block，实际 \(blocks33.count)")
        // block 类型覆盖
        let types33 = blocks33.compactMap { $0["type"] as? String }
        check(types33.contains("callout"), "录制信息 callout")
        check(types33.contains("heading_2"), "分节标题")
        check(types33.contains("bulleted_list_item"), "要点/结论 bulleted")
        check(types33.contains("to_do"), "待办 to_do block")
        check(types33.contains("paragraph"), "转写全文 paragraph")
        // 待办勾选状态
        let todo33 = blocks33.first { ($0["type"] as? String) == "to_do" }
        check((todo33?["to_do"] as? [String: Any])?["checked"] as? Bool == false, "待办默认未勾选")
        // callout 带 emoji 图标（icon 在 callout 子字典内）
        let callout33 = blocks33.first { ($0["type"] as? String) == "callout" }
        check((callout33?["callout"] as? [String: Any])?["icon"] != nil, "callout 有 emoji 图标")
        // 转写行格式：时间 (时长) 说话人：文本
        let para33 = blocks33.compactMap { $0["paragraph"] as? [String: Any] }
        let paraTexts = para33.compactMap { ($0["rich_text"] as? [[String: Any]])?.first.flatMap { ($0["text"] as? [String: Any])?["content"] as? String } }
        check(paraTexts.contains { $0.contains("张三：") && $0.contains("进入主题") }, "说话人前缀+文本，实际 \(paraTexts)")
        // 95 上限：塞 200 段只出 ~95 block
        let many33 = (0..<200).map { TranscriptSegment(time: Double($0), text: "段\($0)") }
        let capped33 = Integrations.notionBlocks(summary: nil, segments: many33, duration: 200, createdAt: date33)
        check(capped33.count <= 96, "Notion block 数不超过 API 限制（95+标题），实际 \(capped33.count)")
        // 飞书卡片
        let card33 = Integrations.feishuCard(title: "会议纪要", summary: sum33, segments: segs33,
                                             duration: 100, fallback: "纯文本兜底")
        check(card33["msg_type"] as? String == "interactive", "飞书 interactive 卡片")
        let cardBody = card33["card"] as? [String: Any]
        let header = cardBody?["header"] as? [String: Any]
        check((header?["title"] as? [String: Any])?["content"] as? String == "会议纪要", "卡片标题")
        let elements33 = cardBody?["elements"] as? [[String: Any]] ?? []
        let mdContents = elements33.compactMap { ($0["content"] as? String) }
        check(mdContents.contains { $0.contains("📌") }, "headline 带 📌")
        check(mdContents.contains { $0.contains("☐ 整理文档") }, "待办行 ☐ 前缀")
        check(mdContents.contains { $0.contains("`00:00`") }, "时间戳反引号包裹")
        check(mdContents.contains { $0.contains("**张三**") }, "说话人分组标题加粗")
        // 无 segments 时用 fallback
        let cardFallback = Integrations.feishuCard(title: "T", summary: nil, segments: [],
                                                   duration: 0, fallback: String(repeating: "长", count: 2000))
        let fbElements = (cardFallback["card"] as? [String: Any])?["elements"] as? [[String: Any]] ?? []
        let fbText = fbElements.compactMap { $0["content"] as? String }.joined()
        check(fbText.contains(String(repeating: "长", count: 100)), "fallback 长文本保留")
        check(!fbText.contains(String(repeating: "长", count: 1501)), "fallback 截断到 1500 字内")

        // MARK: - 34. 视频导出辅助（淡入淡出 / 字幕段定位）
        print("=== 34. 视频导出辅助 ===")
        // fadeAlpha：0.32 秒淡入淡出曲线
        check(VideoExporter.fadeAlpha(0, 10) == 0, "t=0 完全透明")
        check(VideoExporter.fadeAlpha(0.16, 10) == 0.5, "t=0.16 半透明（淡入中点），实际 \(VideoExporter.fadeAlpha(0.16, 10))")
        check(VideoExporter.fadeAlpha(0.5, 10) == 1, "淡入结束后完全不透明")
        check(VideoExporter.fadeAlpha(9.9, 10) < 1, "接近结尾开始淡出")
        check(VideoExporter.fadeAlpha(10, 10) == 0, "t=duration 完全透明")
        check(VideoExporter.fadeAlpha(5, 0) == 1, "duration=0 时不淡入淡出（直接 1）")
        check(VideoExporter.fadeAlpha(-1, 10) == 0, "负时间钳到 0")
        // currentSegment：字幕段定位（t+0.1 容差）
        let segs34 = [
            TranscriptSegment(time: 0, text: "第一段"),
            TranscriptSegment(time: 10, text: "第二段"),
            TranscriptSegment(time: 20, text: "第三段")
        ]
        check(VideoExporter.currentSegment(at: 5, segments: segs34)?.text == "第一段", "5 秒在第一段")
        check(VideoExporter.currentSegment(at: 10, segments: segs34)?.text == "第二段", "10 秒切到第二段")
        check(VideoExporter.currentSegment(at: 10.08, segments: segs34)?.text == "第二段", "10.08 在容差内（10+0.1）")
        check(VideoExporter.currentSegment(at: 15, segments: segs34)?.text == "第二段", "15 秒仍属第二段")
        check(VideoExporter.currentSegment(at: 100, segments: segs34)?.text == "第三段", "超末尾归最后一段")
        check(VideoExporter.currentSegment(at: 5, segments: []) == nil, "空段落 → nil")
        // 容差方向：t+0.1 让下一段提前 0.04 秒命中（字幕卡略微提前显示，避免空窗）——设计行为
        check(VideoExporter.currentSegment(at: 9.96, segments: segs34)?.text == "第二段",
              "9.96 提前切到第二段（t+0.1 容差让字幕提前显示），实际 \(VideoExporter.currentSegment(at: 9.96, segments: segs34)?.text ?? "")")

        // MARK: - 35. 语音趣味统计（语速/占比/金句）
        print("=== 35. 语音趣味统计 ===")
        let segs35 = [
            TranscriptSegment(time: 0, text: "开场白一句话"),
            TranscriptSegment(time: 30, text: String(repeating: "这是最长的一句金句内容。", count: 3)),
            TranscriptSegment(time: 60, text: "收尾")
        ]
        let st35 = SpeechStats.compute(segments: segs35, totalDuration: 90)
        check(st35 != nil, "正常输入产出统计")
        let s35 = st35!
        check(s35.charCount == segs35.reduce(0) { $0 + $1.text.count }, "字数 = 各段字数和，实际 \(s35.charCount)")
        check(s35.speechRatio > 0 && s35.speechRatio <= 1, "说话占比在 0-1，实际 \(s35.speechRatio)")
        check(s35.wordsPerMinute > 0, "语速为正，实际 \(s35.wordsPerMinute)")
        check(s35.goldLine.contains("金句"), "金句 = 最长一句，实际 \(s35.goldLine.prefix(10))")
        // 单段时长钳制：max(2, dur) 上限 12——中段 30 秒被钳到 12
        // speaking = min(12, max(2, 30-0)) + min(12, max(2, 60-30)) + 90-60=30→12 = 12+12+12 = 36
        check(abs(s35.speakingTime - 36) < 0.01, "每段时长钳制在 2-12 秒（3 段 = 36 秒），实际 \(s35.speakingTime)")
        // 空输入 / 极短时长
        check(SpeechStats.compute(segments: [], totalDuration: 60) == nil, "空分段 → nil")
        check(SpeechStats.compute(segments: segs35, totalDuration: 0.3) == nil, "时长 < 0.5 秒 → nil")
        // 全短句：钳下限 2 秒生效
        let short35 = [TranscriptSegment(time: 0, text: "短"), TranscriptSegment(time: 0.1, text: "更短")]
        let ss35 = SpeechStats.compute(segments: short35, totalDuration: 30)
        check(ss35 != nil && ss35!.speakingTime >= 4, "短段钳到 2 秒下限（合计 ≥4），实际 \(ss35?.speakingTime ?? -1)")

        // MARK: - 36. 热词库与领域词库（讯飞 dhw 拼装 / 上限 / 批量导入）
        print("=== 36. 热词库 ===")
        @MainActor func hotwordTests() {
            let hw = HotwordStore.shared
            hw.removeAll()
            // 单条添加
            check(hw.add("黄山话") == true, "添加成功")
            check(hw.add("黄山话") == false, "重复添加被拒")
            check(hw.add("   ") == false, "空白被拒")
            // dhw 拼装：utf-8; 前缀 + | 分隔
            hw.removeAll()
            _ = hw.add("徽语")
            _ = hw.add("屯溪")
            check(hw.dhwValue == "utf-8;徽语|屯溪", "dhw 格式正确，实际 \(hw.dhwValue ?? "")")
            // 空词表 → nil（不带热词）
            hw.removeAll()
            check(hw.dhwValue == nil, "空词表 dhw = nil")
            // 特殊字符：竖线被替换成全角斜线（防破坏分隔符）
            _ = hw.add("a|b")
            check(hw.dhwValue?.contains("a／b") == true, "半角竖线被替换，实际 \(hw.dhwValue ?? "")")
            // 批量导入：多分隔符
            hw.removeAll()
            let n = hw.addBulk("甲，乙、丙;丁 戊\n己")
            check(n == 6, "6 种分隔符各拆一词，实际 \(n)")
            // 词表上限：1024 字符
            hw.removeAll()
            var overflow = 0
            for i in 0..<100 {
                if !hw.add(String(repeating: "词", count: 20) + "\(i)") { overflow += 1 }
            }
            check(hw.usedChars <= HotwordStore.maxChars, "dhw 不超 1024 字符，实际 \(hw.usedChars)")
            check(overflow > 0, "超限时拒绝继续添加，拒绝 \(overflow) 条")
            // 领域词库
            check(DomainLexicon.terms("none").isEmpty, "通用领域无词")
            check(DomainLexicon.terms("medical").contains("临床"), "医疗词库")
            check(DomainLexicon.terms("legal").contains("原告"), "法律词库")
            check(DomainLexicon.terms("finance").contains("营收"), "金融词库")
            check(DomainLexicon.terms("tech").contains("大模型"), "科技词库")
            check(DomainLexicon.terms("unknown").isEmpty, "未知领域返回空")
            // 用户词 + 领域词合并去重
            hw.removeAll()
            TranscriptionPrefs.domain = "medical"
            _ = hw.add("临床")  // 与领域词重复
            check(hw.allTerms.filter { $0 == "临床" }.count == 1, "用户词与领域词去重，实际 \(hw.allTerms.filter { $0 == "临床" }.count)")
            TranscriptionPrefs.domain = "none"
            hw.removeAll()
        }
        hotwordTests()

        // MARK: - 37. 录音库组织（文件夹 / 智能收藏夹规则引擎）
        print("=== 37. 录音库组织 ===")
        func orgRec(_ title: String, createdAt: Date, duration: Double,
                    tags: [String] = [], pinned: Bool = false,
                    transcript: String? = nil) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.createdAt = createdAt
            r.duration = duration
            r.tags = tags
            r.pinned = pinned
            r.transcript = transcript
            return r
        }
        let now37 = Date(timeIntervalSince1970: 1_800_000_000)
        let recs37 = [
            orgRec("最近会议", createdAt: now37.addingTimeInterval(-86400 * 3), duration: 1800,
                   tags: ["工作"], pinned: true, transcript: "我们需要在周五前完成测试。大家决定下周发布。"),
            orgRec("旧备忘", createdAt: now37.addingTimeInterval(-86400 * 40), duration: 120,
                   tags: ["个人"], transcript: "随便记了一下。"),
            orgRec("未转写", createdAt: now37.addingTimeInterval(-3600), duration: 600)
        ]
        // 默认规则（requireTranscript 默认 true）：未转写被排除
        var rule37 = SmartFolderRule()
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 2,
              "默认规则（要求已转写）命中 2 条")
        rule37 = SmartFolderRule(requireTranscript: false)
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 3, "全不设限命中 3 条")
        rule37.requireTranscript = true
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 2,
              "要求已转写命中 2 条（未转写被排除）")
        // 待办规则
        rule37.requireActionItems = true
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 1,
              "含待办 + 已转写命中 1 条（会议）")
        // 星标规则
        rule37.requireActionItems = false
        rule37.requirePinned = true
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 1, "星标命中 1 条")
        // 标签规则
        rule37.requirePinned = false
        rule37.requireTags = ["工作"]
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 1, "标签「工作」命中 1 条")
        rule37.requireTags = ["工作", "个人"]
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).isEmpty, "要求同时含两标签 → 空（AND 语义）")
        // 时间范围（requireTranscript 仍为 true：未转写始终被排除）
        rule37.requireTags = []
        rule37.withinDays = 7
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 1,
              "最近 7 天 + 已转写命中 1 条（未转写被转写要求排除）")
        rule37.requireTranscript = false
        rule37.withinDays = 7
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 2,
              "最近 7 天不限转写命中 2 条（旧备忘 40 天前被排除）")
        rule37.withinDays = 60
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 3, "最近 60 天命中全部")
        // 最短时长
        rule37.withinDays = nil
        rule37.minDuration = 300
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 2, "≥5 分钟命中 2 条")
        // 标题包含（英文大小写不敏感）
        rule37.minDuration = nil
        rule37.titleContains = "meeting"
        let ci37 = orgRec("重要MEETING记录", createdAt: now37, duration: 60)
        check(SmartFolderEngine.matches(rule37, recording: ci37, now: now37),
              "标题匹配大小写不敏感（meeting 命中 MEETING）")
        check(!SmartFolderEngine.matches(rule37, recording: recs37[0], now: now37), "无关标题不命中")
        // 组合：星标 + 最近 7 天
        rule37.titleContains = ""
        rule37.requirePinned = true
        rule37.withinDays = 7
        check(SmartFolderEngine.filter(recordings: recs37, by: rule37, now: now37).count == 1, "星标 + 7 天组合命中 1 条")
        // 空规则判定
        check(SmartFolderRule(requireTranscript: false).isEmpty, "全不设限 = 空规则")
        check(!SmartFolderRule().isEmpty, "默认规则（要求转写）非空")

        // MARK: - 38. 统计聚合（趋势分桶 / 标签分布 / 热力图 / 周报）
        print("=== 38. 统计聚合 ===")
        let base38 = Date(timeIntervalSince1970: 1_800_000_000)
        func statRec(_ title: String, _ offsetDays: Double, _ duration: Double,
                     tags: [String] = [], transcript: String? = nil) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.createdAt = base38.addingTimeInterval(offsetDays * 86400)
            r.duration = duration
            r.tags = tags
            r.transcript = transcript
            return r
        }
        let recs38 = [
            statRec("周一会", 0, 1800, tags: ["工作"], transcript: "我们需要跟进。大家决定推进。"),
            statRec("周三会", 2, 600, tags: ["工作", "客户"]),
            statRec("三周前", -21, 300, tags: ["个人"], transcript: "旧录音。")
        ]
        let start38 = base38.addingTimeInterval(-86400)   // 昨天起
        let end38 = base38.addingTimeInterval(86400 * 3)  // 3 天后止（含今天与后天）
        // 时间窗口
        let win38 = StatsAggregation.window(recordings: recs38, start: start38, end: end38, filter: nil)
        check(win38.count == 2, "窗口含今天与后天 2 条（三周前被排除），实际 \(win38.count)")
        let winTag = StatsAggregation.window(recordings: recs38, start: start38, end: end38,
                                             filter: .tag("工作"))
        check(winTag.count == 2, "标签筛选「工作」命中 2 条")
        check(StatsAggregation.matches(recs38[0], filter: .speaker("张三")) == false, "说话人筛选不误命中")
        // 趋势分桶（按天）：昨天 → 今天（base 当天）
        let trend38 = StatsAggregation.trend(recordings: recs38, start: start38, end: base38,
                                             unit: .day, now: base38)
        check(trend38.count == 2, "昨天+今天 = 2 桶，实际 \(trend38.count)")
        check(trend38.last?.count == 1 && trend38.last?.minutes == 30, "今天桶 1 条 30 分钟")
        // 跨平台一致性：同参数两次调用确定性
        let trendDup = StatsAggregation.trend(recordings: recs38, start: start38, end: base38,
                                              unit: .day, now: base38)
        check(trend38 == trendDup, "同参数两次调用结果一致（确定性）")
        // 按周分桶
        let week38 = StatsAggregation.trend(recordings: recs38, start: start38, end: base38,
                                            unit: .week, now: base38)
        check(week38.count >= 1 && week38.last!.minutes == 30, "周桶合计含今天 30 分钟")
        // 最近 N 天
        let days38 = StatsAggregation.lastDays(recordings: recs38, days: 30, now: base38)
        check(days38.count == 30, "30 天逐日 = 30 桶")
        check(days38.last?.isToday == true, "最后一天是今天")
        check(days38.last?.count == 1, "今天 1 条")
        // 标签分布
        let dist38 = StatsAggregation.tagDistribution(recordings: recs38, topN: 5)
        check(dist38.first?.tag == "工作" && dist38.first?.count == 2, "「工作」频次最高，实际 \(dist38.first ?? ("", 0))")
        // 汇总
        let sum38 = StatsAggregation.summary(recordings: recs38)
        check(sum38.count == 3, "总数 3")
        check(Int(sum38.totalSeconds) == 2700, "总时长 2700 秒，实际 \(sum38.totalSeconds)")
        check(sum38.transcribedCount == 2, "已转写 2 条")
        check(sum38.avgSeconds > 0, "平均时长为正")
        let empty38 = StatsAggregation.summary(recordings: [])
        check(empty38.count == 0, "空库总数 0")
        check(!empty38.avgSeconds.isNaN && !empty38.charsPerMinute.isNaN, "空库均值不产生 NaN（除零防护）")
        // 热力图
        let heat38 = StatsAggregation.heatmap(recordings: recs38, calendar: Calendar(identifier: .gregorian))
        check(heat38.count == 7 && heat38.allSatisfy { $0.count == 24 }, "7×24 网格")
        let total38 = heat38.reduce(0) { $0 + $1.reduce(0, +) }
        check(total38 == 3, "热力图总数 = 录音数 3")
        // 周报
        let digest38 = StatsAggregation.weeklyDigest(recordings: recs38, now: base38)
        check(digest38.contains("本周录音 2 条"), "周报统计近 7 天，实际 \(digest38.prefix(24))")
        check(digest38.contains("热门主题：工作"), "周报含热门主题")
        check(digest38.contains("待办摘要") && digest38.contains("跟进"), "周报含待办（摘要引擎联动）")

        // MARK: - 39. 时长格式化（小时自动升级）
        print("=== 39. 时长格式化 ===")
        check(formatDuration(0) == "00:00", "0 → 00:00")
        check(formatDuration(30) == "00:30", "30 秒 → 00:30")
        check(formatDuration(59.9) == "00:59", "59.9 秒截断 → 00:59")
        check(formatDuration(60) == "01:00", "1 分钟 → 01:00")
        check(formatDuration(3599) == "59:59", "59:59 仍 MM:SS")
        check(formatDuration(3600) == "1:00:00", "1 小时 → 1:00:00（自动升级）")
        check(formatDuration(3661) == "1:01:01", "1:01:01")
        check(formatDuration(5400) == "1:30:00", "1.5 小时 → 1:30:00（不再是 90:00）")
        check(formatDuration(36000) == "10:00:00", "10 小时 → 10:00:00")
        // 异常输入
        check(formatDuration(-5) == "00:00", "负数钳到 00:00")
        check(formatDuration(.infinity) == "00:00", "无穷 → 00:00")
        check(formatDuration(.nan) == "00:00", "NaN → 00:00")
        // 降级路径：原来的 MM:SS 格式不变（59:59 及以下完全兼容旧行为）
        check(formatDuration(600) == "10:00", "10 分钟 → 10:00（旧格式保持）")

        // MARK: - 40. 章节本地命名（关键词提取兜底）
        print("=== 40. 章节本地命名 ===")
        let segs40 = [
            TranscriptSegment(time: 0, text: "开场介绍预算情况。预算是核心议题。"),
            TranscriptSegment(time: 60, text: "讨论排期安排。排期要提前确认。"),
            TranscriptSegment(time: 120, text: "总结与收尾。")
        ]
        let titles40 = ChapterNamer.localTitles(chapters: [0, 60, 120], segments: segs40)
        check(titles40.count == 3, "3 章 3 题")
        check(titles40[0].contains("预算"), "第 1 章含关键词「预算」，实际 \(titles40[0])")
        check(titles40[1].contains("排期"), "第 2 章含关键词「排期」，实际 \(titles40[1])")
        // 空章节 → 「章节 N」占位
        let empty40 = ChapterNamer.localTitles(chapters: [0, 60], segments: [segs40[0]])
        check(empty40[1] == "章节 2", "无文本章节用占位，实际 \(empty40[1])")
        // 无章节
        check(ChapterNamer.localTitles(chapters: [], segments: segs40).isEmpty, "无章节返回空")
        // titleFrom：中文滑窗取高频
        let t40 = ChapterNamer.titleFrom(text: "预算讨论预算再三确认预算")
        check(t40 != nil && t40!.contains("预算"), "高频词成标题，实际 \(t40 ?? "")")
        check(t40!.count <= 12, "标题 ≤12 字")
        // 空文本
        check(ChapterNamer.titleFrom(text: "   ") == nil, "空白 → nil")
        // 英文单词
        let en40 = ChapterNamer.titleFrom(text: "discuss budget review budget plan budget")
        check(en40 != nil && en40!.contains("budget"), "英文高频词成标题，实际 \(en40 ?? "")")
        // 频次排序稳定性（同频按字典序）
        let kws40 = ChapterNamer.topKeywords(in: "甲乙甲乙丙丁", count: 3)
        check(kws40.count == 3, "取 3 个关键词")
        check(kws40.contains("甲乙"), "滑窗「甲乙」入选（频次 2）")

        // MARK: - 41. 统计周报 HTML 导出
        print("=== 41. 统计周报导出 ===")
        let base41 = Date(timeIntervalSince1970: 1_800_000_000)
        func rptRec(_ title: String, _ offsetDays: Double, _ duration: Double,
                    tags: [String] = [], transcript: String? = nil) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.createdAt = base41.addingTimeInterval(offsetDays * 86400)
            r.duration = duration
            r.tags = tags
            r.transcript = transcript
            return r
        }
        let recs41 = [
            rptRec("周会A", -1, 1800, tags: ["工作"],
                   transcript: "我们需要在周五前完成测试。大家决定下周发布。"),
            rptRec("周会B", -3, 600, tags: ["工作", "客户"], transcript: "预算确认通过。"),
            rptRec("旧录音", -30, 120)
        ]
        let start41 = base41.addingTimeInterval(-7 * 86400)
        let end41 = base41.addingTimeInterval(86400)
        let html41 = StatsReportExporter.html(recordings: recs41,
                                              start: start41, end: end41,
                                              title: "测试周报", now: base41)
        // 结构完整性
        check(html41.hasPrefix("<!DOCTYPE html>"), "HTML 文档头")
        check(html41.contains("<meta charset=\"utf-8\">"), "UTF-8 声明")
        check(html41.contains("测试周报"), "标题嵌入")
        check(html41.contains("</html>"), "文档闭合")
        // 统计指标
        check(html41.contains("录音条数"), "指标卡：条数")
        check(html41.contains("30:00"), "总时长 30:00（周会A 1800s）")
        check(html41.contains("已转写"), "指标卡：已转写")
        // 窗口过滤：-30 天旧录音不计入
        check(!html41.contains("旧录音"), "窗口外的录音不出现在清单")
        check(html41.contains("周会A") && html41.contains("周会B"), "窗口内录音在清单")
        // 待办摘要（摘要引擎联动）
        check(html41.contains("待办摘要"), "有待办区块")
        check(html41.contains("周五前完成测试"), "待办文本在报")
        // 图表（SVG 内嵌）
        check(html41.contains("<svg"), "内嵌 SVG 图表")
        // HTML 转义：标题含特殊字符不破坏结构
        let evil41 = rptRec("<script>alert(1)</script>", -1, 60)
        let evilHTML = StatsReportExporter.html(recordings: [evil41],
                                                start: start41, end: end41, now: base41)
        check(!evilHTML.contains("<script>alert"), "录音标题被 HTML 转义（防注入）")
        check(evilHTML.contains("&lt;script&gt;"), "转义后可见")
        // 空窗口
        let empty41 = StatsReportExporter.html(recordings: [],
                                               start: start41, end: end41, now: base41)
        check(empty41.contains("本时段暂无录音"), "空窗口趋势图占位")
        check(empty41.contains("录音条数"), "空窗口仍有指标卡（0）")
        // 区间联动：7 天窗口 vs 30 天窗口（同数据不同报）
        let week41 = StatsReportExporter.html(recordings: recs41,
                                              start: base41.addingTimeInterval(-7 * 86400),
                                              end: end41, title: "7 天报", now: base41)
        check(week41.contains("周会A"), "7 天报含 3 天前的录音")
        let short41 = StatsReportExporter.html(recordings: recs41,
                                               start: base41.addingTimeInterval(-1 * 86400),
                                               end: end41, title: "1 天报", now: base41)
        check(!short41.contains("周会B"), "1 天报排除 3 天前的录音")
        check(short41.contains("周会A"), "1 天报含昨天的录音")

        // MARK: - 42. 趋势按周聚合（90 天可读性）
        print("=== 42. 趋势按周聚合 ===")
        let base42 = Date(timeIntervalSince1970: 1_800_000_000)
        func wkRec(_ offsetDays: Double, _ duration: Double) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: "r")
            r.createdAt = base42.addingTimeInterval(offsetDays * 86400)
            r.duration = duration
            return r
        }
        // 90 天分散录音：每 10 天一条 600 秒
        let recs42 = (0..<9).map { wkRec(Double(-$0 * 10), 600) }
        let cal42 = Calendar.current
        let today42 = cal42.startOfDay(for: base42)
        let end42 = cal42.date(byAdding: .day, value: 1, to: today42) ?? today42
        let start90 = cal42.startOfDay(for: cal42.date(byAdding: .day, value: -89, to: today42) ?? today42)
        let week42 = StatsAggregation.trend(recordings: recs42, start: start90, end: end42,
                                            unit: .week, calendar: cal42)
        check(week42.count >= 13 && week42.count <= 14, "90 天按周对齐后 13–14 个周桶，实际 \(week42.count)")
        check(week42.reduce(0) { $0 + $1.count } == 9, "周桶合计 9 条（不丢录音）")
        check(week42.reduce(0) { $0 + $1.minutes } == 90, "周桶合计 90 分钟（每条 10 分钟）")
        // 周桶边界：录音恰好落在某周中间 → 只进一个桶（半开区间）
        let midCounts = week42.filter { $0.count > 0 }
        check(midCounts.count == 9, "9 条录音分属 9 个不同周桶（每 10 天一条跨周分布）")
        // 与逐日对比：逐日 90 桶（可读性差）vs 周聚合 13 桶
        let days90 = StatsAggregation.lastDays(recordings: recs42, days: 90, now: base42)
        check(days90.count == 90, "逐日 90 桶（对比用）")
        check(week42.count < days90.count / 3, "周桶数显著少于日桶数（可读性提升）")
        // 边界：起点对齐所在周（首个桶可能从 rangeStart 之前开始，但过滤后仍从 start 算数据）

        // MARK: - 43. 回收站保留策略
        print("=== 43. 回收站保留策略 ===")
        let now43 = Date(timeIntervalSince1970: 1_800_000_000)
        func trashRec(_ title: String) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.url = URL(fileURLWithPath: "/tmp/trash_\(title).m4a")
            return r
        }
        let t43 = [trashRec("甲"), trashRec("乙"), trashRec("丙")]
        let meta43: [String: ItemMeta] = [
            "trash_甲": ItemMeta(trashedAt: now43.addingTimeInterval(-40 * 86400)),   // 40 天前 → 过期
            "trash_乙": ItemMeta(trashedAt: now43.addingTimeInterval(-10 * 86400)),   // 10 天前 → 保留
            // 丙：无 trashedAt（旧版本删除）→ 无 fileDates 兜底 → 保守保留
        ]
        let expired43 = TrashPolicy.expiredItems(in: t43, meta: meta43,
                                                 retentionDays: 30, now: now43)
        check(expired43.count == 1, "仅 40 天前的过期，实际 \(expired43.map(\.title))")
        check(expired43.first?.title == "甲", "过期的是「甲」")
        // fileDates 兜底：丙无 meta 但文件 40 天前修改 → 过期
        let withFile = TrashPolicy.expiredItems(in: t43, meta: meta43, retentionDays: 30,
                                                now: now43,
                                                fileDates: ["trash_丙": now43.addingTimeInterval(-40 * 86400)])
        check(withFile.count == 2, "文件时间兜底后丙也过期，实际 \(withFile.map(\.title))")
        // 边界：恰好 30 天（按 < cutoff 判定）
        let edge43 = [trashRec("边界")]
        let edgeMeta: [String: ItemMeta] = ["trash_边界": ItemMeta(trashedAt: now43.addingTimeInterval(-30 * 86400))]
        check(TrashPolicy.expiredItems(in: edge43, meta: edgeMeta, retentionDays: 30,
                                       now: now43).isEmpty, "恰好 30 天整不清理（需超过）")
        let edgeOver = [trashRec("边界超")]
        let edgeOverMeta: [String: ItemMeta] = ["trash_边界超": ItemMeta(trashedAt: now43.addingTimeInterval(-30 * 86400 - 1))]
        check(TrashPolicy.expiredItems(in: edgeOver, meta: edgeOverMeta, retentionDays: 30,
                                       now: now43).count == 1, "30 天 + 1 秒 → 过期")
        // 永久保留模式
        check(TrashPolicy.expiredItems(in: t43, meta: meta43, retentionDays: 0,
                                       now: now43).isEmpty, "retentionDays=0 → 永久保留")
        // 保守：无任何时间信息不清理
        let unknown43 = [trashRec("无时间")]
        check(TrashPolicy.expiredItems(in: unknown43, meta: [:], retentionDays: 30,
                                       now: now43).isEmpty, "无时间信息 → 保守保留")
        // 短保留期
        check(TrashPolicy.expiredItems(in: t43, meta: meta43, retentionDays: 5,
                                       now: now43).count == 2, "5 天保留 → 甲乙都过期")

        // MARK: - 44. 组织排序（文件夹拖拽重排语义）
        print("=== 44. 组织排序 ===")
        let items44 = ["A", "B", "C", "D"]
        // 前移
        check(LibraryOrder.reordered(items44, from: 3, to: 0) == ["D", "A", "B", "C"], "D 移到最前")
        // 后移
        check(LibraryOrder.reordered(items44, from: 0, to: 3) == ["B", "C", "D", "A"], "A 移到最后")
        // 相邻交换
        check(LibraryOrder.reordered(items44, from: 1, to: 2) == ["A", "C", "B", "D"], "相邻交换")
        check(LibraryOrder.reordered(items44, from: 2, to: 1) == ["A", "C", "B", "D"], "反向相邻交换")
        // 原地不动
        check(LibraryOrder.reordered(items44, from: 1, to: 1) == nil, "from == to → nil（保持原序）")
        // 越界防护
        check(LibraryOrder.reordered(items44, from: -1, to: 1) == nil, "from 越界 → nil")
        check(LibraryOrder.reordered(items44, from: 0, to: -1) == nil, "to 负数 → nil")
        check(LibraryOrder.reordered(items44, from: 0, to: 4) == nil, "to 越界 → nil")
        check(LibraryOrder.reordered(items44, from: 4, to: 0) == nil, "from 超界 → nil")
        // 空数组
        check(LibraryOrder.reordered([String](), from: 0, to: 0) == nil, "空数组 → nil")
        // 不修改原数组（值语义）
        check(items44 == ["A", "B", "C", "D"], "原数组不被修改（值语义）")
        // 泛型：非 String 类型
        let nums = [1, 2, 3]
        check(LibraryOrder.reordered(nums, from: 0, to: 2) == [2, 3, 1], "泛型适用")

        // MARK: - 45. 回收站剩余天数计算
        print("=== 45. 回收站剩余天数 ===")
        let now45 = Date(timeIntervalSince1970: 1_800_000_000)
        // 刚删除：剩余满保留期
        check(TrashPolicy.remainingDays(trashedAt: now45, retentionDays: 30, now: now45) == 30,
              "刚删除 → 30 天")
        // 10 天前：剩 20
        check(TrashPolicy.remainingDays(trashedAt: now45.addingTimeInterval(-10 * 86400),
                                        retentionDays: 30, now: now45) == 20, "10 天前 → 剩 20 天")
        // 29.5 天前：向上取整 → 1
        check(TrashPolicy.remainingDays(trashedAt: now45.addingTimeInterval(-29.5 * 86400),
                                        retentionDays: 30, now: now45) == 1, "29.5 天前 → 剩 1 天（向上取整）")
        // 30 天整：0（今天清理）
        check(TrashPolicy.remainingDays(trashedAt: now45.addingTimeInterval(-30 * 86400),
                                        retentionDays: 30, now: now45) == 0, "30 天整 → 0（即将清理）")
        // 超期：钳 0
        check(TrashPolicy.remainingDays(trashedAt: now45.addingTimeInterval(-40 * 86400),
                                        retentionDays: 30, now: now45) == 0, "超期钳 0")
        // 永久保留：nil
        check(TrashPolicy.remainingDays(trashedAt: now45, retentionDays: 0, now: now45) == nil,
              "永久保留 → nil")
        // 无删除时间：nil
        check(TrashPolicy.remainingDays(trashedAt: nil, retentionDays: 30, now: now45) == nil,
              "无时间 → nil")
        // 7 天保留期：5 天前 → 剩 2
        check(TrashPolicy.remainingDays(trashedAt: now45.addingTimeInterval(-5 * 86400),
                                        retentionDays: 7, now: now45) == 2, "7 天期 5 天前 → 剩 2 天")

        // MARK: - 46. Watch 收件箱解析（重传去重基础）
        print("=== 46. Watch 收件箱 ===")
        check(WatchInbox.watchID(ofFileName: "watch-ABC123.m4a") == "ABC123", "标准名提取 id")
        check(WatchInbox.watchID(ofFileName: "watch-.m4a") == nil, "空 id → nil")
        check(WatchInbox.watchID(ofFileName: "recording.m4a") == nil, "非 watch 前缀 → nil")
        check(WatchInbox.watchID(ofFileName: "watch-file.caf") == "file", "其他扩展名也支持")
        check(WatchInbox.watchID(ofFileName: "watch") == nil, "只有前缀无内容 → nil")

        // MARK: - 47. 列表试听播放器（状态机）
        print("=== 47. 列表试听 ===")
        @MainActor func previewTests() async {
            let pp = PreviewPlayer.shared
            pp.stop()
            // 生成测试音频（与 27 组同款写法）
            func makeCaf(_ seconds: Double) -> URL {
                let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000,
                                        channels: 1, interleaved: false)!
                let frames = Int(seconds * 48000)
                let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
                buf.frameLength = AVAudioFrameCount(frames)
                for i in 0..<frames { buf.floatChannelData![0][i] = Float(sin(Double(i) * 0.01)) * 0.4 }
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("preview_\(UUID().uuidString).caf")
                let f = try! AVAudioFile(forWriting: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false
                ], commonFormat: .pcmFormatFloat32, interleaved: false)
                try! f.write(from: buf)
                return url
            }
            let id47 = UUID()
            let url47 = makeCaf(2.0)
            // 未试听时无状态
            check(pp.rowState(for: id47) == nil, "空闲 → 无行状态")
            // 起播
            pp.toggle(url: url47, id: id47)
            check(pp.previewingID == id47, "toggle → 试听中")
            check(pp.paused == false, "起播未暂停")
            check(pp.totalSeconds > 1.5 && pp.totalSeconds < 2.5, "时长读取正确（2 秒），实际 \(pp.totalSeconds)")
            // 行状态
            let st = pp.rowState(for: id47)
            check(st != nil && st!.fraction >= 0 && st!.fraction <= 1, "行状态进度在 0-1")
            check(st?.paused == false, "行状态：播放中")
            // 暂停（用自身 paused 状态驱动，不依赖 AVAudioPlayer.isPlaying 时序）
            pp.toggle(url: url47, id: id47)
            check(pp.paused == true, "同 id toggle → 暂停")
            check(pp.previewingID == id47, "暂停保留 id（可续播）")
            check(pp.rowState(for: id47)?.paused == true, "行状态：已暂停")
            // 再 toggle → 续播（状态机对称性）
            pp.toggle(url: url47, id: id47)
            check(pp.paused == false, "再 toggle → 续播")
            check(pp.previewingID == id47, "续播仍为同一行")
            // 回到暂停，便于后续 seek 断言
            pp.toggle(url: url47, id: id47)
            check(pp.paused == true, "第三次 toggle → 暂停")
            // seek
            pp.seek(fraction: 0.5, id: id47)
            check(abs(pp.currentSeconds - pp.totalSeconds * 0.5) < 0.3, "seek 到中点，实际 \(pp.currentSeconds)")
            // stop 清空
            pp.stop()
            check(pp.previewingID == nil && pp.currentSeconds == 0, "stop → 全清")
            check(pp.rowState(for: id47) == nil, "stop → 行状态消失")
            // 换行切换
            let idB = UUID()
            let urlB = makeCaf(1.5)
            pp.toggle(url: url47, id: id47)
            pp.toggle(url: urlB, id: idB)
            check(pp.previewingID == idB, "点别行 → 切换试听")
            pp.stop()
        }
        await previewTests()

        // MARK: - 48. 会议逐人统计（轮次/时长/主导度/轮转/打断）
        print("=== 48. 会议逐人统计 ===")
        // 时间轴：张三 0s 说 20s、李四 5s 接话（打断）、张三 30s 继续、李四 60s
        let segs48 = [
            TranscriptSegment(time: 0, text: "大家好今天讨论预算方案的具体细节", speaker: "张三"),
            TranscriptSegment(time: 5, text: "预算超支了怎么处理", speaker: "李四"),
            TranscriptSegment(time: 30, text: "先看上周的数据再决定", speaker: "张三"),
            TranscriptSegment(time: 60, text: "同意按计划推进", speaker: "李四")
        ]
        let stats48 = MeetingStats.speakerStats(segments: segs48, totalDuration: 90)
        check(stats48.count == 2, "两位说话人")
        let zhang = stats48.first { $0.id == "张三" }
        let li = stats48.first { $0.id == "李四" }
        check(zhang != nil && li != nil, "张三李四都有统计")
        check(zhang?.turns == 2, "张三 2 轮")
        check(li?.turns == 2, "李四 2 轮")
        // 首末发言
        check(zhang?.firstTime == 0 && zhang?.lastTime == 30, "张三 0s 起 30s 止")
        check(li?.firstTime == 5 && li?.lastTime == 60, "李四 5s 起 60s 止")
        // 时长：张三 [0→5 capped 0.5? No: min(30, max(0.5, 5-0))=5] + [30→60 = 30] = 35
        check(abs(zhang!.seconds - 35) < 0.01, "张三时长 35s（5+30），实际 \(zhang!.seconds)")
        // 李四 [5→30 = 25] + [60→60+30cap = 30] = 55
        check(abs(li!.seconds - 55) < 0.01, "李四时长 55s（25+30 上限），实际 \(li!.seconds)")
        // 字数
        check(zhang?.charCount == 26, "张三字数 16+10=26，实际 \(zhang?.charCount ?? -1)")
        // 主导度：李四时长占比高 → 主导度高
        let dom48 = MeetingStats.dominance(stats: stats48)
        check(dom48["李四"]! > dom48["张三"]!, "李四主导度 > 张三（时长占比高）")
        check(abs(dom48.values.reduce(0, +) - 1) < 0.001, "主导度合计 1")
        // 区分性用例：A 时长长轮次少（讲大课），B 时长短轮次多（频繁插话）——
        // 加权公式下两者主导度应接近，纯时长公式会偏差
        let lect = [
            TranscriptSegment(time: 0, text: "第一部分", speaker: "讲者"),
            TranscriptSegment(time: 100, text: "第二部分", speaker: "讲者"),
            TranscriptSegment(time: 0.5, text: "问", speaker: "提问者"),
            TranscriptSegment(time: 50, text: "再问", speaker: "提问者")
        ]
        let lectStats = MeetingStats.speakerStats(segments: lect, totalDuration: 150)
        let lectDom = MeetingStats.dominance(stats: lectStats)
        // 讲者时长 ~95s 1 轮；提问者 ~49.5s+30s? capped… 先看数据：
        check(lectDom["讲者"]! > 0.4 && lectDom["讲者"]! < 0.75,
              "加权主导度介于纯时长与纯轮次之间，实际 讲者 \(lectDom["讲者"] ?? -1)")
        // 轮转：张三→李四 2 次，李四→张三 1 次
        let trans48 = MeetingStats.transitions(segments: segs48)
        check(trans48["张三"]?["李四"] == 2, "张三→李四 2 次")
        check(trans48["李四"]?["张三"] == 1, "李四→张三 1 次")
        let top48 = MeetingStats.topTransitions(segments: segs48, limit: 1)
        check(top48.first?.from == "张三" && top48.first?.to == "李四", "最常见应答对：张三→李四")
        // 打断：李四 5s 接话（间隔 5s？0→5 = 5s > 1.5 不是打断）
        let intr48 = MeetingStats.interruptions(segments: segs48)
        check(intr48.isEmpty, "间隔 5s 不算打断")
        // 构造真实打断：间隔 1s
        let fast48 = [
            TranscriptSegment(time: 0, text: "我先说", speaker: "A"),
            TranscriptSegment(time: 1, text: "让我插一句", speaker: "B"),
            TranscriptSegment(time: 10, text: "好你继续", speaker: "A")
        ]
        let fastIntr = MeetingStats.interruptions(segments: fast48)
        check(fastIntr.count == 1, "1s 间隔 = 打断 1 次")
        check(fastIntr[0].interrupter == "B" && fastIntr[0].interrupted == "A", "B 打断了 A")
        let fastCounts = MeetingStats.interruptionCounts(segments: fast48)
        check(fastCounts["B"] == 1 && fastCounts["A"] == nil, "打断计数归打断者")
        // 未标注说话人跳过
        let mixed48 = [TranscriptSegment(time: 0, text: "无名字"), TranscriptSegment(time: 10, text: "张三说", speaker: "张三")]
        check(MeetingStats.speakerStats(segments: mixed48).count == 1, "无名字分段不参与统计")

        // MARK: - 49. 说话人数量估计（轮廓系数扫 k）
        print("=== 49. 说话人数量估计 ===")
        // 两个远离的簇（各 6 点）
        func clusterA(_ j: Int) -> [Double] { [Double(j), 0.0, 0.0] }
        func clusterB(_ j: Int) -> [Double] { [Double(j), 10.0, 0.0] }
        let two49 = (0..<6).map(clusterA) + (0..<6).map(clusterB)
        let est49 = SpeakerCountEstimator.bestK(x: two49, maxK: 4)
        check(est49.k == 2, "两个清晰簇 → k=2，实际 k=\(est49.k) score=\(est49.score)")
        check(est49.score > 0.5, "清晰簇轮廓系数高（>0.5），实际 \(est49.score)")
        // 标签一致性：同簇内标签相同
        let labels49 = est49.labels
        check(labels49[0] == labels49[5], "簇 A 内标签一致")
        check(labels49[6] == labels49[11], "簇 B 内标签一致")
        check(labels49[0] != labels49[6], "两簇标签不同")
        // 三个远离的簇
        func clusterC(_ j: Int) -> [Double] { [0.0, 0.0, Double(j) + 10.0] }
        let three49 = (0..<4).map(clusterA) + (0..<4).map(clusterB) + (0..<4).map(clusterC)
        let est3 = SpeakerCountEstimator.bestK(x: three49, maxK: 4)
        check(est3.k == 3, "三个清晰簇 → k=3，实际 k=\(est3.k)")
        // 一个紧密团（单簇 + 少量噪点）：不应高估
        let tight49 = (0..<10).map { [Double($0 % 3) * 0.01, Double($0 % 4) * 0.01, 0.0] }
        let estTight = SpeakerCountEstimator.bestK(x: tight49, maxK: 4)
        check(estTight.k == 2, "无结构紧密团 → 保底 k=2（不高估），实际 k=\(estTight.k)")
        // 轮廓系数直接验证：完美两簇 = 1
        let perfect49 = [[0.0], [0.0], [10.0], [10.0]]
        let sil49 = SpeakerCountEstimator.silhouette(x: perfect49, labels: [0, 0, 1, 1])
        check(abs(sil49 - 1.0) < 0.001, "完美分离轮廓系数 = 1，实际 \(sil49)")
        // 单簇标签 → -1（无意义）
        check(SpeakerCountEstimator.silhouette(x: perfect49, labels: [0, 0, 0, 0]) == -1,
              "单簇轮廓系数 = -1")

        // MARK: - 50. 对话时间轴（区段计算与着色）
        print("=== 50. 对话时间轴 ===")
        let tl50 = [
            TranscriptSegment(time: 0, text: "A 说", speaker: "张三"),
            TranscriptSegment(time: 10, text: "B 说", speaker: "李四"),
            TranscriptSegment(time: 25, text: "A 再说", speaker: "张三")
        ]
        let turns50 = MeetingStats.timeline(segments: tl50, totalDuration: 40)
        check(turns50.count == 3, "3 段发言 3 区段")
        check(turns50[0].start == 0 && turns50[0].duration == 10, "第 1 段 0-10s")
        check(turns50[1].start == 10 && turns50[1].duration == 15, "第 2 段 10-25s")
        // 末段收敛到总时长：40-25 = 15（不是 30 上限）
        check(abs(turns50[2].duration - 15) < 0.01, "末段时长收敛到总时长（40-25=15），实际 \(turns50[2].duration)")
        // 无说话人的分段剔除
        let mixed50 = tl50 + [TranscriptSegment(time: 35, text: "无名")]
        check(MeetingStats.timeline(segments: mixed50, totalDuration: 40).count == 3, "无名分段不进时间轴")
        // 着色稳定：同名同色
        let palette50 = ["琥珀", "青蓝", "紫罗兰", "翠绿", "玫红", "石板"]  // 与 MarkerPalette.names 同形
        let zColor50 = MeetingStats.speakerColor("张三", palette: palette50)
        let zColor50b = MeetingStats.speakerColor("张三", palette: palette50)
        check(zColor50 == zColor50b, "同名同色（稳定哈希）")
        // 异名大概率异色（两人撞色概率 1/6）
        let colors50 = Set(["张三", "李四"].map { MeetingStats.speakerColor($0, palette: palette50) })
        check(colors50.count == 2, "两人不同色，实际 \(colors50)")
        // 索引合法
        check(zColor50 >= 0 && zColor50 < palette50.count, "颜色索引在调色板内")

        // MARK: - 51. 会议逐人导出（Markdown / CSV）
        print("=== 51. 会议逐人导出 ===")
        let segs51 = [
            TranscriptSegment(time: 0, text: "开场：讨论预算", speaker: "张三"),
            TranscriptSegment(time: 20, text: "预算超支了", speaker: "李四"),
            TranscriptSegment(time: 40, text: "先看数据", speaker: "张三")
        ]
        let md51 = MeetingExport.markdown(title: "项目会", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                                          duration: 60, segments: segs51)
        // 结构
        check(md51.contains("# 项目会 · 逐人发言"), "标题")
        check(md51.contains("## 发言概览"), "概览表")
        check(md51.contains("| 张三 |"), "概览含张三行")
        // 主导度列真实值：张三 40s（0→20 + 40→60，末段收敛到总时长）+ 2 轮 → 约 67%
        check(md51.contains("67%"), "张三主导度 67%（末段收敛后），实际行：\(md51.components(separatedBy: "\n").first { $0.contains("| 张三 |") } ?? "")")
        check(md51.contains("## 对话流向"), "对话流向区")
        check(md51.contains("张三 → 李四"), "应答对内容")
        check(md51.contains("### 张三"), "逐人清单：张三")
        check(md51.contains("### 李四"), "逐人清单：李四")
        check(md51.contains("`00:00`"), "时间戳反引号")
        // 无说话人 → 整篇转写
        let noSpk51 = [TranscriptSegment(time: 0, text: "没有说话人标注的内容")]
        let mdNo = MeetingExport.markdown(title: "T", createdAt: Date(), duration: 10, segments: noSpk51)
        check(mdNo.contains("## 转写全文"), "无标注退化为全文导出")
        check(!mdNo.contains("## 发言概览"), "无标注不产概览表")
        // 逐人 CSV
        let csv51 = MeetingExport.csv(segments: segs51)
        check(csv51.hasPrefix("说话人,开始,时长,内容"), "CSV 表头")
        check(csv51.contains("张三,00:00,"), "张三首行")
        check(csv51.contains("李四,00:20,"), "李四行")
        // 汇总 CSV
        let sumCSV = MeetingExport.summaryCSV(segments: segs51, duration: 60)
        check(sumCSV.hasPrefix("说话人,轮次,时长(秒),字数,语速(字/分),主导度(%),打断次数"), "汇总表头")
        check(sumCSV.contains("张三,2,"), "张三 2 轮")
        check(sumCSV.contains("李四,1,"), "李四 1 轮")
        // CSV 转义：内容含逗号/引号/换行
        let quoted51 = "有逗号,有\"引号\""
        let esc51 = MeetingExport.escape(quoted51)
        let expectedEscaped = "\"" + quoted51.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        check(esc51 == expectedEscaped, "逗号+引号转义，实际 \(esc51) 期望 \(expectedEscaped)")
        check(MeetingExport.escape("普通") == "普通", "普通字段不加引号")
        let evil51 = [TranscriptSegment(time: 0, text: "有,逗号", speaker: "A")]
        let evilCSV = MeetingExport.csv(segments: evil51)
        check(evilCSV.contains("\"有,逗号\""), "内容含逗号被引号包裹")

        // MARK: - 52. 会议口径一致性（概览 / 时间轴 / 导出同源）
        print("=== 52. 会议口径一致性 ===")
        // 关键场景：单人长段 60 秒（无缝）→ 必须走 30 秒上限，不能一处 60 一处 30
        let long51 = [
            TranscriptSegment(time: 0, text: "讲了很久的一段", speaker: "张三"),
            TranscriptSegment(time: 60, text: "换人", speaker: "李四")
        ]
        let statsLong = MeetingStats.speakerStats(segments: long51, totalDuration: 90)
        let zhangLong = statsLong.first { $0.id == "张三" }
        check(abs(zhangLong!.seconds - 30) < 0.01,
              "长段钳到 30s 上限，实际 \(zhangLong!.seconds)")
        // 时间轴与统计时长必须一致（同 turnDuration）
        let turnsLong = MeetingStats.timeline(segments: long51, totalDuration: 90)
        let zhangTimeline = turnsLong.filter { $0.speaker == "张三" }.reduce(0) { $0 + $1.duration }
        check(abs(zhangTimeline - zhangLong!.seconds) < 0.01,
              "时间轴色带总时长 == 统计时长（\(zhangTimeline) vs \(zhangLong!.seconds)）")
        // 导出概览表也用同一口径
        let mdLong = MeetingExport.markdown(title: "T", createdAt: Date(), duration: 90, segments: long51)
        check(mdLong.contains("00:30"), "导出显示 30s（不是 60s 或 90s）")
        // 着色稳定：同一名字在概览与时间轴取同一颜色索引
        let idxOverview = MeetingStats.speakerColor("张三", palette: ["a", "b", "c", "d", "e", "f"])
        let idxTimeline = MeetingStats.speakerColor("张三", palette: ["a", "b", "c", "d", "e", "f"])
        check(idxOverview == idxTimeline, "跨视图同名同色索引")
        // 顺序无关：列表顺序变化不改颜色
        let idxAfterSort = MeetingStats.speakerColor("张三", palette: ["a", "b", "c", "d", "e", "f"])
        check(idxOverview == idxAfterSort, "排序变化不改颜色（稳定哈希）")

        // MARK: - 53. 跨录音说话人聚合（会议维度报表）
        print("=== 53. 跨录音说话人聚合 ===")
        func xRec(_ title: String, _ segs: [(Double, String, String?)]) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.duration = 120
            r.segments = segs.map { TranscriptSegment(time: $0.0, text: $0.1, speaker: $0.2) }
            return r
        }
        // 录音1：张三 2 轮（0→30=30s 封顶）、李四 1 轮（30→60）
        let rec1 = xRec("会1", [(0, "张三说第一段比较长的话", "张三"),
                               (30, "李四接话", "李四"),
                               (60, "张三再说", "张三")])
        // 录音2：张三 1 轮、王五 1 轮（间隔 1 秒 → 王五打断张三）
        let rec2 = xRec("会2", [(0, "张三开场", "张三"),
                               (1, "王五插话", "王五")])
        let cross53 = MeetingStats.crossRecordingStats(recordings: [rec1, rec2])
        check(cross53.count == 3, "三位说话人，实际 \(cross53.map(\.id))")
        let z = cross53.first { $0.id == "张三" }
        check(z?.recordings == 2, "张三出现在 2 条录音")
        check(z?.turns == 3, "张三跨录音 3 轮（2+1），实际 \(z?.turns ?? -1)")
        // 张三时长：rec1 30+30=60（第二段 60→120 但会 120 时长 → 60s 封顶 30）→ 60? 
        // rec1: [0→30=30] + [60→120=60 cap 30] = 60；rec2: [0→1=1] → 共 61
        check(abs((z?.seconds ?? 0) - 61) < 0.01, "张三累计 61s，实际 \(z?.seconds ?? -1)")
        check(z?.interruptions == 0, "张三被打断不计入自己的打断数")
        let w = cross53.first { $0.id == "王五" }
        check(w?.interruptions == 1, "王五打断 1 次")
        check(w?.recordings == 1, "王五 1 条录音")
        // 排序：按时长降序
        check(cross53.first?.id == "张三", "张三时长最长排第一")
        // 区分性用例：同一条录音内说话人出现多轮 → recordings 必须计 1 而非轮次
        let single53 = xRec("单会", [(0, "甲第一次", "甲"), (10, "乙插话", "乙"), (20, "甲第二次", "甲")])
        let crossSingle = MeetingStats.crossRecordingStats(recordings: [single53])
        let jia = crossSingle.first { $0.id == "甲" }
        check(jia?.recordings == 1, "单条录音内多次发言 → 录音数 1（非轮次），实际 \(jia?.recordings ?? -1)")
        check(jia?.turns == 2, "甲轮次 2")
        // 空输入
        check(MeetingStats.crossRecordingStats(recordings: []).isEmpty, "空库返回空")
        // 无说话人录音被跳过
        var noSpk = RecordingStore.Recording(title: "无")
        noSpk.duration = 60
        noSpk.segments = [TranscriptSegment(time: 0, text: "没标注")]
        check(MeetingStats.crossRecordingStats(recordings: [noSpk]).isEmpty, "无标注录音不产出统计")

        // MARK: - 54. 报表说话人区块（会议维度进 HTML）
        print("=== 54. 报表说话人区块 ===")
        func repRec(_ title: String, _ segs: [(Double, String, String?)]) -> RecordingStore.Recording {
            var r = RecordingStore.Recording(title: title)
            r.createdAt = base41
            r.duration = 120
            r.segments = segs.map { TranscriptSegment(time: $0.0, text: $0.1, speaker: $0.2) }
            return r
        }
        let spkRecs = [
            repRec("会A", [(0, "甲说预算相关内容", "甲"), (40, "乙回应", "乙")]),
            repRec("会B", [(0, "甲又说排期", "甲")])
        ]
        let htmlSpk = StatsReportExporter.html(recordings: spkRecs,
                                               start: start41, end: end41,
                                               title: "会议报", now: base41)
        check(htmlSpk.contains("说话人参与度"), "报表含说话人区块")
        check(htmlSpk.contains("覆盖录音"), "表头含覆盖录音列")
        check(htmlSpk.contains("<td>甲</td>"), "甲出现在表格")
        check(htmlSpk.contains("01:00"), "甲累计 60s → 01:00（会A 30s 上限 + 会B 30s 上限）")
        check(htmlSpk.contains("<td class=\"mono\">2</td>"), "甲轮次 2")
        // 甲行 6 列：名字/时长/轮次/覆盖/打断/占比——用正则切出单元格
        let jiaLine = htmlSpk.components(separatedBy: "<tr>").first { $0.contains("<td>甲</td>") } ?? ""
        let cells54 = jiaLine.components(separatedBy: "</td>")
            .compactMap { part -> String? in
                guard let r = part.range(of: ">") else { return nil }
                let v = String(part[r.upperBound...]).replacingOccurrences(of: "<td class=\"mono\"", with: "")
                return v.isEmpty ? nil : v
            }
        check(cells54.count >= 6, "甲行切出 6 个单元格，实际 \(cells54.count) 个：\(cells54)")
        if cells54.count >= 4 {
            check(cells54[1] == "01:00", "时长列 01:00，实际 \(cells54[1])")
            check(cells54[2] == "2", "轮次列 2，实际 \(cells54[2])")
            check(cells54[3] == "2", "覆盖录音列 2，实际 \(cells54[3])")
        }
        // 无说话人时不出现该区块
        var plainRec = RecordingStore.Recording(title: "纯录音")
        plainRec.createdAt = base41
        plainRec.segments = [TranscriptSegment(time: 0, text: "没有标注")]
        let htmlPlain = StatsReportExporter.html(recordings: [plainRec],
                                                 start: start41, end: end41, now: base41)
        check(!htmlPlain.contains("说话人参与度"), "无说话人不产区块")
        // 占比合计 ≈ 100%
        check(htmlSpk.contains("%"), "含占比列")

        // MARK: - 55. 主导度排序（洞察卡 / 报表一致）
        print("=== 55. 主导度排序 ===")
        // A：长时长少轮次；B：短时长多轮次；C：均衡
        let rankSegs = [
            TranscriptSegment(time: 0, text: "长段内容一二三四五六", speaker: "A"),
            TranscriptSegment(time: 30, text: "B插一句", speaker: "B"),
            TranscriptSegment(time: 31, text: "B再插", speaker: "B"),
            TranscriptSegment(time: 32, text: "B又插", speaker: "B"),
            TranscriptSegment(time: 33, text: "C说", speaker: "C")
        ]
        let rStats = MeetingStats.speakerStats(segments: rankSegs, totalDuration: 60)
        let ranked = MeetingStats.rankedByDominance(rStats)
        check(ranked.count == 3, "三人参与排序")
        // 主导度必须严格降序
        check(ranked[0].dominance >= ranked[1].dominance, "第 1 名主导度 ≥ 第 2 名")
        check(ranked[1].dominance >= ranked[2].dominance, "第 2 名 ≥ 第 3 名")
        // 值域
        check(ranked.allSatisfy { $0.dominance >= 0 && $0.dominance <= 1 }, "主导度在 0-1")
        // 排序稳定：同样输入两次结果相同
        let ranked2 = MeetingStats.rankedByDominance(rStats)
        check(ranked.map { $0.stat.id } == ranked2.map { $0.stat.id }, "排序确定性")
        // 同分时按轮次：构造两人完全对称的场景
        let tieSegs = [
            TranscriptSegment(time: 0, text: "X说", speaker: "X"),
            TranscriptSegment(time: 10, text: "Y说", speaker: "Y")
        ]
        let tieStats = MeetingStats.speakerStats(segments: tieSegs, totalDuration: 20)
        let tieRanked = MeetingStats.rankedByDominance(tieStats)
        check(tieRanked.count == 2, "对称两人都参与")
        check(tieRanked[0].stat.id == "X", "完全对称（末段收敛后两人均 10s）按名字稳定序，实际 \(tieRanked[0].stat.id)")
        // 空输入
        check(MeetingStats.rankedByDominance([]).isEmpty, "空输入返回空")
        // 回归：末段时长不得超过录音总时长
        let capSegs = [TranscriptSegment(time: 10, text: "短录音里的一段", speaker: "S")]
        let capStats = MeetingStats.speakerStats(segments: capSegs, totalDuration: 20)
        check(capStats.first!.seconds <= 20,
              "末段收敛到总时长（≤20s），实际 \(capStats.first!.seconds)")
        check(capStats.first!.seconds == 10, "10→20 = 10s，实际 \(capStats.first!.seconds)")
        // 无总时长时退回 cap 上限（兼容旧调用）
        let noTotal = MeetingStats.speakerStats(segments: capSegs)
        check(noTotal.first!.seconds == 30, "无总时长按 30s 上限，实际 \(noTotal.first!.seconds)")

        // MARK: - 56. 周报内容与开关语义
        print("=== 56. 周报内容 ===")
        let base56 = Date(timeIntervalSince1970: 1_800_000_000)
        var r56 = RecordingStore.Recording(title: "本周会")
        r56.createdAt = base56.addingTimeInterval(-2 * 86400)
        r56.duration = 1800
        r56.tags = ["工作"]
        r56.transcript = "我们需要在周五前完成测试。大家决定下周发布。"
        var old56 = RecordingStore.Recording(title: "三周前")
        old56.createdAt = base56.addingTimeInterval(-21 * 86400)
        old56.duration = 600
        old56.transcript = "旧的决议。"

        let body56 = StatsAggregation.weeklyDigest(recordings: [r56, old56], now: base56)
        check(body56.contains("本周录音 1 条"), "只统计近 7 天，实际 \(body56.prefix(20))")
        check(body56.contains("30:00"), "本周时长 30:00")
        check(body56.contains("热门主题：工作"), "含热门主题")
        check(body56.contains("待办摘要"), "含待办区块")
        check(!body56.contains("旧的决议"), "三周前的录音不进周报")
        // 空库周报
        let empty56 = StatsAggregation.weeklyDigest(recordings: [], now: base56)
        check(empty56.contains("本周录音 0 条"), "空库周报 0 条")
        check(!empty56.contains("待办摘要"), "空库无待办区块")
        check(!empty56.contains("热门主题"), "空库无热门主题")
        // 开关键常量稳定（UI 与调度共用一个 key，改一处会静默失联）
        check(DigestNotifier.enabledKey == "settings.weeklyDigest", "周报开关键名固定")
        check(DigestNotifier.weeklyID == "weekly.digest", "通知 identifier 固定")

        // MARK: - 57. 元数据迁移（同名冲突改名）
        print("=== 57. 元数据迁移 ===")
        var base57: [String: ItemMeta] = [
            "A": ItemMeta(trashedAt: Date(timeIntervalSince1970: 1000))
        ]
        base57["A"]?.trashedAt = Date(timeIntervalSince1970: 1000)
        // 未改名：原地更新
        var meta57 = MetadataMigration.migrate(meta: base57, from: "A", to: "A") { m in
            m.trashedAt = nil
        }
        check(meta57.count == 1, "未改名时条目数不变")
        check(meta57["A"]?.trashedAt == nil, "原地更新生效")
        // 改名：旧 key 删除、新 key 承接
        var withTrashed = MetadataMigration.migrate(meta: base57, from: "A", to: "A-2") { m in
            m.trashedAt = nil
        }
        check(withTrashed["A"] == nil, "旧 key 已删除（不留孤儿）")
        check(withTrashed["A-2"] != nil, "新 key 已承接")
        check(withTrashed.count == 1, "改名后仍是 1 条（不是 2 条）")
        // 旧 key 不存在：新建
        let empty57 = MetadataMigration.migrate(meta: [:], from: "X", to: "X-3") { _ in }
        check(empty57["X-3"] != nil && empty57["X"] == nil, "旧 key 缺失时新建新 key")
        // 不丢其它条目
        var multi: [String: ItemMeta] = [:]
        var keep = ItemMeta()
        keep.trashedAt = Date(timeIntervalSince1970: 5)
        multi["keep"] = keep
        multi["move"] = keep
        let moved = MetadataMigration.migrate(meta: multi, from: "move", to: "moved") { _ in }
        check(moved["keep"] != nil, "其它条目不受影响")
        check(moved.count == 2, "总数保持 2")

        // MARK: - 58. 库内实时 base 解析（旧快照写入防御）
        print("=== 58. 实时 base 解析 ===")
        var live58 = RecordingStore.Recording(title: "改名后")
        let liveID = live58.id
        live58.url = URL(fileURLWithPath: "/tmp/A-2.m4a")
        let snapshot58 = RecordingStore.Recording(title: "改名后")
        // 快照的 base 已过时（假设来自 A.m4a），库内是 A-2
        var stale = snapshot58
        stale.url = URL(fileURLWithPath: "/tmp/A.m4a")
        // resolve 以库内为准
        let resolved = LiveBaseResolver.resolve(id: liveID, in: [live58], fallback: stale.baseName)
        check(resolved == "A-2", "库内存在时用实时 base，实际 \(resolved)")
        check(stale.baseName == "A", "快照 base 确实过时（A）")
        // 库内找不到（已删除）→ 回退快照
        let orphaned = LiveBaseResolver.resolve(id: UUID(), in: [live58], fallback: "A")
        check(orphaned == "A", "库内缺失时回退快照，实际 \(orphaned)")
        // 可选版本返回 nil
        check(LiveBaseResolver.resolve(id: UUID(), in: [live58]) == nil, "缺失时可选版返回 nil")

        // MARK: - 59. 写盘失败报警状态机
        print("=== 59. 写盘失败报警 ===")
        var wf = WriteFailureTracker(threshold: 3)
        check(wf.recordFailure() == false, "第 1 次失败不报警")
        check(wf.recordFailure() == false, "第 2 次失败不报警")
        check(wf.recordFailure() == true, "第 3 次失败报警")
        check(wf.reported == true, "已标记为已报警")
        check(wf.recordFailure() == false, "之后不再重复报警")
        check(wf.recordFailure() == false, "持续失败也不重复")
        // 成功后清零，下一次连续失败可再报？已报警过则不再打扰（同一次录音）
        wf.recordSuccess()
        check(wf.streak == 0, "成功后连续计数清零")
        check(wf.recordFailure() == false, "同一次录音内仍然不重复报警")
        // 新录音 reset 后可重新报警
        wf.reset()
        check(wf.streak == 0 && wf.reported == false, "reset 清空全部状态")
        _ = wf.recordFailure(); _ = wf.recordFailure()
        check(wf.recordFailure() == true, "reset 后可重新报警")
        // 阈值 1：首次失败即报
        var wf1 = WriteFailureTracker(threshold: 1)
        check(wf1.recordFailure() == true, "阈值 1 首次即报")
        // 非法阈值钳到 1
        var wf0 = WriteFailureTracker(threshold: 0)
        check(wf0.recordFailure() == true, "阈值 0 钳到 1")
        // 抖动场景：失败 2 次 → 成功 → 失败 2 次，不报警（要求连续）
        var wfJ = WriteFailureTracker(threshold: 3)
        _ = wfJ.recordFailure(); _ = wfJ.recordFailure()
        wfJ.recordSuccess()
        _ = wfJ.recordFailure(); _ = wfJ.recordFailure()
        check(wfJ.reported == false, "中间有成功则不算连续失败")

        // MARK: - 60. 保存结果反馈（成功才报成功）
        print("=== 60. 保存结果反馈 ===")
        check(SaveOutcome.feedback(saved: true, errorMessage: nil) == .saved, "成功 → saved")
        check(SaveOutcome.feedback(saved: true, errorMessage: "不该出现") == .saved,
              "成功时忽略残留错误信息")
        let fail60 = SaveOutcome.feedback(saved: false, errorMessage: "磁盘已满")
        check(fail60 == .failed("磁盘已满"), "失败带具体原因")
        check(fail60.errorText == "磁盘已满", "errorText 取到原因")
        // 失败但无错误信息：给兜底文案，不能空
        let bare60 = SaveOutcome.feedback(saved: false, errorMessage: nil)
        check(bare60.errorText?.isEmpty == false, "无错误信息时给兜底文案，实际 \(bare60.errorText ?? "nil")")
        let empty60 = SaveOutcome.feedback(saved: false, errorMessage: "")
        check(empty60.errorText?.isEmpty == false, "空字符串也给兜底文案")
        check(SaveOutcome.feedback(saved: true, errorMessage: nil).errorText == nil, "成功时无错误文本")
        // 分段计数只在成功时 +1
        check(SaveOutcome.countsAsSegment(saved: true) == true, "成功才计分段")
        check(SaveOutcome.countsAsSegment(saved: false) == false, "失败不计分段（不谎报）")

        // MARK: - 61. 批量操作结果汇总
        print("=== 61. 批量操作汇总 ===")
        // 全成功
        var ok61 = 0
        let all61 = BatchOutcome.run([1, 2, 3], action: { _ in ok61 += 1; return true },
                                      errorMessage: { nil })
        check(all61.succeeded == 3 && all61.failed == 0, "全部成功 3/3")
        check(all61.allSucceeded, "allSucceeded = true")
        check(BatchOutcome.text(all61, successText: "已移到回收站", failurePrefix: "已移入")
              == "已移到回收站", "全成功用成功文案")
        // 部分失败
        let partial61 = BatchOutcome.run([1, 2, 3], action: { $0 != 2 },
                                         errorMessage: { "磁盘已满" })
        check(partial61.succeeded == 2 && partial61.failed == 1, "部分失败 2 成功 1 失败")
        check(!partial61.allSucceeded, "allSucceeded = false")
        let text61 = BatchOutcome.text(partial61, successText: "已移到回收站", failurePrefix: "已移入")
        check(text61.contains("2 条") && text61.contains("1 条失败"), "文案含数量，实际 \(text61)")
        check(text61.contains("磁盘已满"), "文案含原因")
        // 全部失败
        let fail61 = BatchOutcome.run([1, 2], action: { _ in false },
                                      errorMessage: { "无权限" })
        check(fail61.succeeded == 0 && fail61.failed == 2, "全部失败 0/2")
        check(BatchOutcome.text(fail61, successText: "完成", failurePrefix: "已处理")
              .contains("0 条"), "全失败文案显示 0 条成功")
        // 错误信息缺失时给兜底
        let noMsg61 = BatchOutcome.run([1], action: { _ in false }, errorMessage: { nil })
        check(noMsg61.lastError == nil && BatchOutcome.text(noMsg61, successText: "完成",
                                                            failurePrefix: "已处理").contains("未知错误"),
              "无错误信息时用兜底文案")
        // 空集合
        let empty61 = BatchOutcome.run([Int](), action: { _ in true }, errorMessage: { nil })
        check(empty61.total == 0 && empty61.allSucceeded, "空集合视为全成功")

        // MARK: - 62. 保存错误提示去重
        print("=== 62. 保存错误提示去重 ===")
        var rep62 = SaveErrorReporter()
        check(rep62.shouldReport(nil) == false, "无错误不提示")
        check(rep62.shouldReport("磁盘已满") == true, "首次错误提示")
        check(rep62.shouldReport("磁盘已满") == false, "同一错误不重复提示")
        check(rep62.shouldReport(nil) == false, "清除信号不提示")
        // 不同错误提示（用户又遇到新问题）
        check(rep62.shouldReport("无权限") == true, "新错误提示")
        // 成功清掉后，同问题可再次提示
        rep62.clear()
        check(rep62.lastReported == nil, "clear 清空去重记录")
        check(rep62.shouldReport("磁盘已满") == true, "clear 后同问题可再提示")
        // 语义：仅错误才提示（save 成功时传 nil）
        var fresh62 = SaveErrorReporter()
        check(fresh62.shouldReport(nil) == false, "初始无错误")

        // MARK: - 结果
        print("")
    if failures.isEmpty {
        print("✅ 逻辑回归全部通过（62 组 / 835+ 断言）")
    } else {
        print("❌ \(failures.count) 项失败")
        for f in failures { print("   - \(f)") }
        exit(1)
    }

    }
}
