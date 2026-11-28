# 逻辑回归测试

这些测试**不启动 App**，而是把真实实现文件与最小 stub 一起编译成独立程序跑断言。
改动核心逻辑后跑一遍，比手动点 UI 快得多，也能覆盖 UI 点不到的边界（转义、列数、编码）。

```bash
Tests/Logic/run.sh
```

输出形如：

```
=== 1. 转写搜索（精确/正则/模糊/跨段）===
...
✅ 逻辑回归全部通过（13 组 / 70+ 断言）
```

失败时会列出每条断言并以退出码 1 结束（可直接接 CI）。

## 覆盖范围

| 组 | 内容 | 真实实现文件 |
|---|---|---|
| 1 | 转写搜索：精确 / 正则 / 模糊 / 跨段 / 大小写 | `TranscriptSearch.swift` |
| 2 | 搜索聚合：命中数、时间分桶、来源排序 | `SearchAggregation.swift` |
| 3 | 搜索结果导出：CSV / MD / JSON / HTML（含 XSS 转义、文件写出） | `SearchResultExporter.swift` |
| 4 | 说话人模糊匹配与自动合并计划 | `SpeakerNameMatcher.swift` |
| 5 | SVG 图表结构与转义 | `SVGCharts.swift` |
| 6 | 说话人合并影响范围（录音数 / 段落数 / 改名清单） | `SpeakerClustering.swift` |
| 7 | 多维表格 CSV：BOM、CRLF、引号转义、列数对齐 | `TableCSVExporter.swift` |
| 8 | 纪要模板序列化往返 | `SummaryTemplate.swift` |
| 9 | 模板分享链接编解码 | `TemplateShareLink.swift` |
| 10 | HTML 导出主题 Codable 往返与自定义 CSS | `SearchResultExporter.swift` |
| 11 | 联系人导出 vCard / CSV | `ContactExporter.swift` |
| 12 | 纠错历史快照与还原 | `ClusterEditHistory.swift` |
| 13 | 增量文本算法（识别结果变短 / 改写 / 重写） | `IncrementalText.swift` |
| 14 | 场景预设：切词、内置预设、增删改、内置不可删 | `ScenePreset.swift` |
| 15 | 自我介绍识别：从转写中提取人名 | `SelfIntroDetector.swift` |
| 16 | 口头禅识别：filler 分段范围与边界（末尾/近距/大小写/trim） | `FillerRemover.swift` |
| 17 | 纪要 Markdown 导出：各分区输出、时长格式化、quotes 修复验证 | `DocumentExporter.swift` |
| 18 | 主题聚类：维度不一致不崩溃、同标签簇去重不丢录音 | `TopicClusterer.swift` |

## 结构

```
Tests/Logic/
├── LogicTests.swift   # 断言主体（@main + @MainActor，兼容 Actor 隔离）
├── stubs.swift        # 最小类型 stub（TranscriptSegment / Recording / GlobalSearch…）
└── run.sh             # swiftc 编译 + 运行
```

`stubs.swift` 只提供**类型形状**（录制记录、段落、全局搜索结果等），
被测逻辑（搜索、导出、合并、增量算法）全部来自 `Sources/RecordingApp/` 的真实文件，
所以测试失败即代表真实功能回归。

新增被测类型时：把对应源文件加进 `run.sh` 的 `SOURCES` 数组，
若它依赖新的 App 类型，在 `stubs.swift` 里补一个最小形状即可。
