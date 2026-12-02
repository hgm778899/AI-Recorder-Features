# 逻辑回归测试

这些测试**不启动 App**，而是把真实实现文件与最小 stub 一起编译成独立程序跑断言。
改动核心逻辑后跑一遍，比手动点 UI 快得多，也能覆盖 UI 点不到的边界（转义、列数、编码）。

```bash
Tests/Logic/run.sh          # 只跑逻辑回归
Tests/Logic/verify_all.sh   # 全量 5 项（构建×3 + 逻辑回归 + iOS 类型检查，CI 同款）
```

`verify_all.sh` 是本地与 CI **共用的同一份验证逻辑**——加检查项只改一处，不会出现
「本地查了 CI 没查」的漂移。加 `--no-gen` 可跳过 XcodeGen（工程已最新时更快）。

输出形如：

```
=== 1. 转写搜索（精确/正则/模糊/跨段）===
...
✅ 逻辑回归全部通过（55 组 / 745+ 断言）
```

失败时会列出每条断言并以退出码 1 结束（可直接接 CI）。

## iOS 源码类型检查

```bash
Tests/Logic/verify_ios.sh
```

`Sources/RecordingAppiOS/` 下的代码在 iOS target 中编译，而该 target 内嵌 Watch App：
本机若未安装 **watchOS 模拟器运行时**，`xcodebuild` 会因 actool 编译资源目录失败，
整个 iOS target 无法构建 —— 这会掩盖 `RecordingAppiOS` 自身的编译错误。

该脚本改用 `swiftc -typecheck` 直接校验 iOS 源码，能发现：

- iOS 专属源码的编译错误
- 只在 `#if os(iOS)` 分支里出现、macOS 构建看不到的警告（如 MainActor 隔离问题）

## CI

`.github/workflows/build-test.yml` 在每次 push / PR 上执行：生成工程 → macOS 构建（零警告）→
逻辑回归 → iOS 类型检查。有任何警告都会判为失败，避免警告随时间累积。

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
| 19 | 声学特征：基频估计（正弦波/直流/静音）、过零率、RMS | `SpeakerFeatures.swift` |
| 20 | 音频编辑：trim / merge / cutRanges 输出时长、重叠与包含区间合并、错误处理 | `AudioEditor.swift` |
| 21 | 电平平滑包络：噪声脉冲抗干扰、响应速度、输入夹取 | `LevelEnvelope.swift` |
| 22 | 录音时钟：暂停冻结时长、多次暂停累计、重复 pause、时间回拨 | `RecordingClock.swift` |
| 23 | 高通滤波：声道独立、复位、限幅、采样率变化自适应 | `HighpassFilter.swift` |
| 24 | 自动停止/分段判定：时间边界、优先级、静音重新计时、触发后不重复 | `AutoStopPolicy.swift` |
| 25 | 重采样：长度换算、抗混叠衰减、语音频带保留、立体声均值、升采样 | `AudioResample.swift` |
| 26 | 语音指令解析：控制命令、标记/要点/待办/结论、语气词剥离、优先级 | `VoiceCommandParser.swift` |
| 27 | ASR 音频读取：文件→16k Int16、范围读取分块、抗混叠、WAV 封装 | `ASRAudio.swift` |
| 28 | 知识库检索：关键词排序、同分按时间、片段时长、段落切分、句子级命中 | `KnowledgeRetrieval.swift` |
| 29 | 字幕导出：SRT/VTT 时间戳格式、最短显示时长、说话人分组、空输入 | `ExportHelper.swift` |
| 30 | 妙记解析：四种时间戳行、说话人前缀剥离、空行分段估时、hms 格式 | `FeishuAPI.swift` |
| 31 | 端到端加密：AES-GCM round-trip、空/二进制数据、错口令认证失败、就绪条件 | `CryptoBox.swift` |
| 32 | 摘要引擎：待办/结论/关键句/关键词抽取、headline 退化、时间换算边界 | `SummaryEngine.swift` |
| 33 | Notion/飞书导出：block 类型覆盖、待办状态、95 上限、说话人分组、fallback 截断 | `IntegrationsExporter.swift` |
| 34 | 视频导出辅助：淡入淡出曲线、字幕段定位容差方向、边界与空段落 | `VideoExporter.swift` |
| 35 | 语音趣味统计：语速/占比/金句、单段时长钳制、空输入与极短时长 | `FunFeatures.swift` |
| 36 | 热词库：dhw 拼装格式、竖线转义、1024 上限双防线、批量导入、领域词去重 | `HotwordStore.swift` |
| 37 | 录音库组织：智能收藏夹规则引擎（AND 标签/时间窗/时长/标题/待办/星标组合） | `LibraryOrganization.swift` |
| 38 | 统计聚合：时间窗口、趋势分桶边界、标签分布、7×24 热力图、周报与 NaN 防护 | `StatsAggregation.swift` |
| 39 | 时长格式化：小时自动升级、截断语义、负数/无穷/NaN 防护 | `TimeFormatting.swift` |
| 40 | 章节本地命名：关键词滑窗标题、空章节占位、频次排序、中英文 | `ChapterNamer.swift` |
| 41 | 统计周报导出：HTML 结构、窗口过滤、待办联动、SVG 图表、XSS 防护、空窗口 | `StatsReportExporter.swift` |
| 42 | 趋势按周聚合：周对齐桶数守恒、半开区间、步进正确性（90 天可读性） | `StatsAggregation.swift` |
| 43 | 回收站策略：30 天保留、边界语义、文件时间兜底、无时间保守保留、永久模式 | `TrashPolicy.swift` |
| 44 | 组织排序：拖拽重排语义（remove+insert）、越界防护、原地不动、值语义 | `LibraryOrganization.swift` |
| 45 | 回收站剩余天数：向上取整、到期钳 0、永久/无时间 nil、短保留期 | `TrashPolicy.swift` |
| 46 | Watch 收件箱：watch-<UUID> 文件名解析 id（重传去重基础） | `TimeFormatting.swift` |
| 47 | 列表试听：toggle 状态机、行状态快照、seek、切换行自动停止 | `PreviewPlayer.swift` |
| 48 | 会议逐人统计：轮次/时长/字数、主导度加权（区分性用例）、轮转矩阵、打断阈值 | `MeetingStats.swift` |
| 49 | 说话人数量估计：轮廓系数扫 k、簇一致性、紧密团不高估、单簇 -1 | `SpeakerCountEstimator.swift` |
| 50 | 对话时间轴：区段计算（末段收敛总时长）、无名剔除、稳定哈希着色 | `MeetingStats.swift` |
| 51 | 会议逐人导出：Markdown 概览/流向/清单、CSV 逐人+汇总、字段转义 | `MeetingExport.swift` |
| 52 | 会议口径一致性：统计/时间轴/导出同源、着色稳定哈希、排序无关 | `MeetingStats.swift` |
| 53 | 跨录音说话人聚合：时长/轮次/打断累计、录音条数去重、按时长排序 | `MeetingStats.swift` |
| 54 | 报表说话人区块：表格列数值精确校验（时长/轮次/覆盖）、无标注不产出 | `StatsReportExporter.swift` |
| 55 | 主导度排序：严格降序、确定性、同分按轮次/名字、末段时长收敛总长 | `MeetingStats.swift` |
| 56 | 周报内容：本周过滤、时长/主题/待办、空库、开关与 identifier 常量稳定 | `DigestNotifier.swift` |
| 57 | 元数据迁移：同名改名时新 key 承接、旧 key 不残留、其余条目不受影响 | `TrashPolicy.swift` |
| 58 | 实时 base 解析：旧快照写入防御（库内优先、缺失回退） | `TrashPolicy.swift` |
| 59 | 写盘失败报警：连续阈值、单次报一次、成功清零、抖动不误报 | `WriteFailureTracker.swift` |
| 60 | 保存结果反馈：成功才报成功、失败带原因、分段计数不谎报 | `WriteFailureTracker.swift` |
| 61 | 批量操作汇总：全/部分/全失败文案、错误缺失兜底、空集合 | `WriteFailureTracker.swift` |
| 62 | 保存错误提示去重：同一错误只弹一次、clear 后可再提示、nil 不弹 | `WriteFailureTracker.swift` |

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
