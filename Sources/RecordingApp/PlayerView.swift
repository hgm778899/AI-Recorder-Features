import SwiftUI
import AVFoundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 录音播放 / 编辑界面
/// macOS 快捷键：空格=播放暂停、⌘S=导出音频、⌘E=分享卡片、⌘F=查找、⌘Z=退出编辑
struct PlayerView: View {
    let recording: RecordingStore.Recording
    /// 打开时定位到的时间点（全局搜索跳转用）
    var initialSeekTime: Double? = nil
    /// 打开时需要高亮的原文片段（句级引用跳转用）
    var highlightText: String? = nil
    /// 额外的高亮片段（多句连续高亮）
    var extraHighlightTexts: [String] = []

    init(recording: RecordingStore.Recording,
         initialSeekTime: Double? = nil,
         highlightText: String? = nil,
         extraHighlightTexts: [String] = []) {
        self.recording = recording
        self.initialSeekTime = initialSeekTime
        self.highlightText = highlightText
        self.extraHighlightTexts = extraHighlightTexts
        // 开发预览：--demo-player/--demo-ai/--demo-details/--demo-tools/--demo-find 直接进入对应分区
        let args = ProcessInfo.processInfo.arguments
        let section = args.contains("--demo-ai") ? 1
            : args.contains("--demo-details") ? 2
            : (args.contains("--demo-tools") || args.contains("--demo-ab")) ? 3 : 0
        _playerSection = State(initialValue: section)
        // 开发预览：--demo-edit 直接进入裁剪编辑态
        if args.contains("--demo-edit") {
            _editing = State(initialValue: true)
        }
        // 开发预览：--demo-ab 预置一段 A-B 选区，便于检查波形高亮
        if args.contains("--demo-ab") {
            _abA = State(initialValue: 42)
            _abB = State(initialValue: 128)
            _abLoop = State(initialValue: true)
        }
    }

    @StateObject private var analyzer = WaveformAnalyzer()
    @StateObject private var transcriber = SpeechTranscriber()
    /// 自我介绍自动命名建议
    @State private var selfIntroSuggestion: SelfIntroDetector.Suggestion?

    @StateObject private var engine = EnginePlayer()
    @State private var currentTime: TimeInterval = 0
    @State private var totalDuration: TimeInterval = 0
    @State private var rate: Float = 1.0
    @State private var pitch: Float = 0
    @State private var loop = false
    @State private var mood: String?
    @State private var toast: String?
    /// 错误提示去重（同一消息只弹一次）
    @State private var saveErrorReporter = SaveErrorReporter()
    @State private var transcribeLanguage: LiveTranscriber.Language = .auto
    @State private var summary: MeetingSummary?
    @State private var chapters: [Double] = []
    @State private var quality: AudioQuality?
    @StateObject private var aiEngine = AIEngine()
    @State private var aiQuestion = ""
    @State private var aiAnswer: String?
    @State private var aiBusy = false
    @State private var longForm: String?
    @State private var longFormBusy = false
    @State private var abA: Double?
    @State private var abB: Double?
    @State private var abLoop = false
    /// 片段导出进行中
    @State private var exportingSegment = false
    /// 收藏片段：新建 / 重命名弹窗
    @State private var clipPrompt: ClipPrompt?
    @State private var clipNameDraft = ""
    /// 正在试听的收藏片段（用于按钮态与结束自动暂停）
    @State private var previewingClipID: UUID?
    @State private var clipPreviewEnd: Double?
    /// 高光合集生成中
    @State private var compilingClips = false
    @StateObject private var reader = SpeechReader()
    @State private var findQuery = ""
    /// 搜索模式：精确 / 正则 / 模糊
    @State private var findMode: TranscriptSearch.Mode = .plain
    /// 是否区分大小写
    @State private var findCaseSensitive = false
    /// 纪要模板编辑面板
    @State private var showTemplateEditor = false
    /// 纪要模板导入面板
    @State private var showTemplateImporter = false
    /// 纪要模板分享面板
    @State private var showTemplateShare = false
    @State private var showMap = false
    @State private var sentiment: AIExtras.Sentiment?
    @State private var chapterTitles: [String] = []
    @State private var showVoiceprintAlert = false
    @State private var voiceprintName = ""
    @State private var editingTranscript = false
    @State private var renameTarget: String? = nil
    @State private var renameText = ""
    /// 当前是否处于标记多选模式
    @State private var markerSelectionMode = false
    /// 多选模式下已选中的标记 id
    @State private var selectedMarkerIDs: Set<String> = []
    @ObservedObject private var undoStack = UndoStack.shared
    /// 是否显示撤销历史面板
    @State private var showUndoHistory = false
    /// 正在编辑的标记点
    @State private var editingMarker: RecordingMarker?
    /// 标记分组筛选（空 = 全部）
    @State private var markerGroupFilter = ""
    @ObservedObject private var groupStore = MarkerGroupStore.shared
    /// 正在内联编辑的分段 id（nil = 未编辑）
    @State private var editingSegmentID: String? = nil
    /// 聚焦中的分段 id
    @FocusState private var focusedSegmentID: String?
    @State private var notes = ""
    @State private var playerSection = 0   // 0转写 1AI 2详情 3工具
    @State private var videoStyle: VideoExporter.Style = VideoExporter.Style.current
    @State private var videoFormat: VideoExporter.Format = VideoExporter.Format.current
    @State private var videoIntro = UserDefaults.standard.object(forKey: "video.intro") as? Bool ?? true
    @State private var videoOutro = UserDefaults.standard.object(forKey: "video.outro") as? Bool ?? true
    @State private var exportingVideo = false
    @ObservedObject private var customTemplates = CustomTemplates.shared

    // 转写
    @State private var transcript: String = ""
    @State private var segments: [TranscriptSegment] = []

    // 编辑
    @State private var editing = false
    @State private var trimStart: Double = 0
    @State private var trimEnd: Double = 1
    @State private var busyText: String?
    @State private var errorText: String?
    @StateObject private var waveformEditorModel = WaveformEditorModel()
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var templateStore = SummaryTemplateStore.shared
    @Namespace private var glassNS

    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss

    private var markers: [RecordingMarker] { store.recordings.first(where: { $0.id == recording.id })?.markers ?? recording.markers }
    private var clips: [RecordingClip] { store.recordings.first(where: { $0.id == recording.id })?.clips ?? recording.clips }

    var body: some View {
        ZStack {
            AppCanvasBackground()

            #if os(macOS)
            macBody
            #else
            VStack(spacing: 0) {
                topBar
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        titleBlock
                        // 说话人概览（顶部常驻，不用滚动就能看到并改名）
                        if !segments.isEmpty && speakerList.count > 1 {
                            speakerOverview
                                .padding(.horizontal, 24)
                        }
                        waveformBlock
                        // 对话时间轴：逐人色带（有分段且有说话人标注时显示）
                        if !segments.isEmpty,
                           segments.contains(where: { !($0.speaker ?? "").isEmpty }) {
                            MeetingTimelineView(
                                turns: MeetingStats.timeline(segments: segments, totalDuration: totalDuration),
                                totalDuration: totalDuration,
                                currentTime: currentTime,
                                onSeek: { t in
                                    seek(toFraction: totalDuration > 0 ? t / totalDuration : 0)
                                },
                                onTurnTap: { idx in
                                    seek(toFraction: totalDuration > 0 ? segments[idx].time / totalDuration : 0)
                                }
                            )
                            .padding(.horizontal, 24)
                        }
                        if !chapters.isEmpty { chapterBar }
                        timeRow
                        controls
                        optionsRow
                        actionRow
                        if editing { waveformEditorPanel }
                        if let busyText {
                            Label(busyText, systemImage: "hourglass")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text(0.6))
                        }
                        if let errorText {
                            Text(errorText)
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                        sectionPicker
                            .id("sectionPicker")
                        switch playerSection {
                        case 0: // 转写
                            VStack(spacing: 10) {
                                languageRow
                                if !markers.isEmpty { markerChips }
                                if !markers.isEmpty && markerSelectionMode { markerBatchBar }
                                if !markers.isEmpty {
                                    MarkerTimelineView(
                                        markers: markers,
                                        duration: totalDuration > 0 ? totalDuration : recording.duration,
                                        currentTime: currentTime,
                                        onSeek: { fraction in
                                            seek(toFraction: fraction)
                                        },
                                        onSelect: { m in
                                            editingMarker = m
                                        },
                                        onMove: { m, newTime in
                                            // 拖拽移动标记位置
                                            store.moveMarker(m, to: newTime, for: recording)
                                            showToast(String(localized: "标记已移到 \(formatDuration(newTime))"))
                                            Haptics.impact()
                                        },
                                        onToggleSelect: { m in
                                            if selectedMarkerIDs.contains(m.id) {
                                                selectedMarkerIDs.remove(m.id)
                                            } else {
                                                selectedMarkerIDs.insert(m.id)
                                            }
                                            Haptics.impact()
                                        },
                                        selectionMode: markerSelectionMode,
                                        selectedIDs: selectedMarkerIDs,
                                        glassNamespace: glassNS
                                    )
                                    .id("markerTimeline")
                                }
                                if !transcript.isEmpty { transcriptPanel }
                                if !transcript.isEmpty { findPanel.id("findPanel") }
                            }
                            .glassGroup(id: "pgTranscript", namespace: glassNS)
                        case 1: // AI
                            VStack(spacing: 10) {
                                moodRow
                                summaryTemplateBar
                                if summary != nil { summaryPanel }
                                if !transcript.isEmpty { aiQAPanel }
                                aiExtraRow
                                if let sentiment { sentimentRow(sentiment) }
                                if let longForm { longFormPanel(longForm) }
                            }
                            .glassGroup(id: "pgAI", namespace: glassNS)
                        case 2: // 详情
                            VStack(spacing: 10) {
                                notesPanel
                                MeetingInsightCard(segments: segments, totalDuration: totalDuration)
                                statsCard
                                if let quality { qualityRow(quality) }
                            }
                            .glassGroup(id: "pgDetail", namespace: glassNS)
                        default: // 工具
                            VStack(spacing: 10) {
                                extraToolsRow
                                abRow
                                clipLibrary
                                documentRow
                                videoExportRow
                            }
                            .glassGroup(id: "pgTools", namespace: glassNS)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .onAppear {
                    // 句级引用跳转：滚动到含高亮句的分段
                    if let hid = highlightedSegmentID {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            withAnimation(.easeOut(duration: 0.3)) {
                                proxy.scrollTo("seg-\(hid)", anchor: .center)
                            }
                        }
                    }
                    // 开发预览：进入非转写分区时自动滚到分区选择器
                    if playerSection > 0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            withAnimation(.easeOut(duration: 0.3)) {
                                proxy.scrollTo("sectionPicker", anchor: .top)
                            }
                        }
                    }
                    // 开发预览：--demo-find / --demo-regex / --demo-fuzzy 直接滚到搜索面板
                    let findDemoFlags = ["--demo-find", "--demo-regex", "--demo-fuzzy"]
                    if findDemoFlags.contains(where: { CommandLine.arguments.contains($0) }) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                            withAnimation(.easeOut(duration: 0.3)) {
                                proxy.scrollTo("findPanel", anchor: .top)
                            }
                        }
                    }
                    // 开发预览：--demo-select 滚到标记 chips（多选面板在其下方）
                    if CommandLine.arguments.contains("--demo-select") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            withAnimation(.easeOut(duration: 0.3)) {
                                proxy.scrollTo("markerChips", anchor: .top)
                            }
                        }
                    }
                    // 开发预览：--demo-timeline 滚到标记时间轴
                    if CommandLine.arguments.contains("--demo-timeline") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                            withAnimation(.easeOut(duration: 0.3)) {
                                proxy.scrollTo("markerTimeline", anchor: .top)
                            }
                        }
                    }
                }
                }
            }
            #endif
        }
        .onAppear {
            transcript = recording.transcript ?? ""
            segments = recording.segments
            // 已有转写时也检查一次自我介绍（打开旧录音同样能自动命名）
            if !segments.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    detectSelfIntro()
                }
            }
            mood = recording.mood
            notes = recording.notes ?? ""
            analyzer.analyze(url: recording.url)
            setupPlayer()
            analyzeQuality()
            // 全局搜索跳转：定位到命中时间
            if let t = initialSeekTime, t > 0, totalDuration > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    engine.seek(to: t)
                    currentTime = t
                }
            }
            // 句级引用跳转：高亮该句（滚动定位在 ScrollViewReader 的 onAppear 里做）
            if let hl = highlightText, !hl.isEmpty {
                applyHighlight(hl)
                // 其它句子一起高亮（多句连续高亮）
                extraHighlightPhrases = extraHighlightTexts.filter { !$0.isEmpty }
                if let idx = segments.firstIndex(where: { $0.text.contains(hl) }) {
                    highlightedSegmentID = segments[idx].id
                }
            }
            // 开发预览：预填一份纪要，便于验证模板化面板与导出分区
            if DemoData.isDemo, summary == nil, !transcript.isEmpty {
                summary = SummaryEngine.summarize(text: transcript,
                                                  duration: totalDuration > 0 ? totalDuration : recording.duration)
            }
            // 开发预览：--demo-video 自动导出字幕视频
            if CommandLine.arguments.contains("--demo-video") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    exportVideo()
                }
            }
            // 开发预览：--demo-cover 自动导出封面
            if CommandLine.arguments.contains("--demo-cover") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    exportCover()
                }
            }
            // 开发预览：--demo-covers 自动导出三种尺寸封面
            if CommandLine.arguments.contains("--demo-covers") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    exportAllCovers()
                }
            }
            // 开发预览：--demo-find 预填搜索词，验证全文搜索面板
            if CommandLine.arguments.contains("--demo-find") {
                findQuery = "方言"
            }
            // 开发预览：--demo-regex 预填正则模式
            if CommandLine.arguments.contains("--demo-regex") {
                findMode = .regex
                findQuery = "第[一二三]是"
            }
            // 开发预览：--demo-fuzzy 预填模糊模式
            if CommandLine.arguments.contains("--demo-fuzzy") {
                findMode = .fuzzy
                findQuery = "黄石话"
            }
            // 开发预览：--demo-select 进入标记多选模式并预选几个
            if CommandLine.arguments.contains("--demo-select") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    markerSelectionMode = true
                    selectedMarkerIDs = Set(markers.prefix(3).map(\.id))
                }
            }
            // 开发预览：--demo-marker 直接打开标记编辑面板
            if CommandLine.arguments.contains("--demo-marker") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    editingMarker = markers.first
                }
            }
            // 开发预览：--demo-template 直接打开模板编辑器
            if CommandLine.arguments.contains("--demo-template") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showTemplateEditor = true
                }
            }
            // 开发预览：--demo-share 直接打开模板分享面板
            if CommandLine.arguments.contains("--demo-share") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showTemplateShare = true
                }
            }
        }
        .onReceive(engine.$currentTime) { t in
            currentTime = t
            if totalDuration <= 0 { totalDuration = engine.totalDuration }
            // 收藏片段试听：到 B 点自动暂停，不进入循环
            if let end = clipPreviewEnd, t >= end - 0.02 {
                clipPreviewEnd = nil
                previewingClipID = nil
                engine.pause()
                engine.seek(to: end)
                currentTime = end
                return
            }
            if abLoop, let a = abA, let b = abB, b > a, t >= b {
                engine.seek(to: a)
            }
        }
        .onDisappear {
            engine.shutdown()
        }
        .sheet(isPresented: $showMap) {
            RecordingsMapView().environmentObject(store)
        }
        .sheet(isPresented: $showTemplateEditor) {
            TemplateEditorSheet(store: templateStore)
        }
        .sheet(isPresented: $showTemplateImporter) {
            TemplateImportSheet(store: templateStore)
        }
        .sheet(isPresented: $showUndoHistory) {
            UndoHistorySheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showTemplateShare) {
            TemplateShareSheet(store: templateStore, templates: [templateStore.current])
        }
        .alert("注册声纹", isPresented: $showVoiceprintAlert) {
            TextField("姓名", text: $voiceprintName)
            Button("注册") {
                VoiceprintStore.shared.register(name: voiceprintName, url: recording.url)
                showToast(String(localized: "已注册声纹：\(voiceprintName)"))
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("用当前录音作为该说话人的声纹样本")
        }
        .alert("自动命名说话人", isPresented: Binding(
            get: { selfIntroSuggestion != nil },
            set: { if !$0 { selfIntroSuggestion = nil } }
        )) {
            Button("改名") {
                if let s = selfIntroSuggestion, let sp = s.speaker {
                    renameSpeaker(from: sp, to: s.name)
                }
                selfIntroSuggestion = nil
            }
            Button("忽略", role: .cancel) { selfIntroSuggestion = nil }
        } message: {
            if let s = selfIntroSuggestion {
                Text(String(localized: "「\(s.speaker ?? "")」说「\(s.quote)」，要改名为「\(s.name)」吗？"))
            }
        }
        .alert("重命名说话人", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("名字", text: $renameText)
            Button("保存") {
                if let old = renameTarget {
                    renameSpeaker(from: old, to: renameText)
                }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        } message: {
            Text("同一条录音里所有这个说话人的段落都会一起改名")
        }
        .alert(clipPrompt?.title ?? "", isPresented: Binding(
            get: { clipPrompt != nil },
            set: { if !$0 { clipPrompt = nil } }
        )) {
            TextField(clipNamePlaceholder, text: $clipNameDraft)
            Button("保存") { commitClipPrompt() }
            Button("取消", role: .cancel) { clipPrompt = nil }
        } message: {
            Text(clipPromptMessage)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.75), in: Capsule())
                    .padding(.bottom, 18)
                    .transition(.opacity)
            }
        }
        .keyboardShortcut("s", modifiers: .command)
        .keyboardShortcut("e", modifiers: .command)
        .keyboardShortcut("f", modifiers: .command)
        .keyboardShortcut("z", modifiers: .command)
        .background(alignment: .topLeading) {
            // 隐藏按钮绑定快捷键实际操作（SwiftUI .keyboardShortcut 仅标记，需 Button 触发）
            HStack {
                Button("") { exportAudioFormat("wav") }.keyboardShortcut("s", modifiers: .command).opacity(0).frame(width:0)
                Button("") { shareCard() }.keyboardShortcut("e", modifiers: .command).opacity(0).frame(width:0)
                Button("") { playerSection = 0; withAnimation { /* ⌘F: 跳转到转写分区 */ } }.keyboardShortcut("f", modifiers: .command).opacity(0).frame(width:0)
                Button("") { if editing { withAnimation { editing = false; trimStart = 0; trimEnd = 1 } } }.keyboardShortcut("z", modifiers: .command).opacity(0).frame(width:0)
            }
        }
        // 元数据/保存错误统一提示（编辑落盘失败可见，不再静默丢失）
        .onReceive(store.$saveErrorMessage) { msg in
            guard let msg, saveErrorReporter.shouldReport(msg) else { return }
            self.showToast(msg)
        }
    }

    // MARK: - Mac 双栏

    #if os(macOS)
    /// 左栏固定播放控制，右栏独立滚动显示转写 / AI / 详情 / 工具
    private var macBody: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(Theme.cardBorder)

            HStack(spacing: 0) {
                macPlayerColumn
                    .frame(width: 470)

                Rectangle()
                    .fill(Theme.cardBorder)
                    .frame(width: 1)

                macDetailColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var macPlayerColumn: some View {
        ScrollView {
            VStack(spacing: 14) {
                titleBlock

                if !segments.isEmpty && speakerList.count > 1 {
                    speakerOverview
                        .padding(.horizontal, 20)
                }

                waveformBlock
                // 对话时间轴（与上方主布局一致）
                if !segments.isEmpty,
                   segments.contains(where: { !($0.speaker ?? "").isEmpty }) {
                    MeetingTimelineView(
                        turns: MeetingStats.timeline(segments: segments, totalDuration: totalDuration),
                        totalDuration: totalDuration,
                        currentTime: currentTime,
                        onSeek: { t in
                            seek(toFraction: totalDuration > 0 ? t / totalDuration : 0)
                        },
                        onTurnTap: { idx in
                            seek(toFraction: totalDuration > 0 ? segments[idx].time / totalDuration : 0)
                        }
                    )
                    .padding(.horizontal, 20)
                }
                if !chapters.isEmpty { chapterBar }
                timeRow
                controls
                optionsRow
                    .padding(.horizontal, 20)
                    .padding(.top, 2)

                #if !os(macOS)
                if editing { waveformEditorPanel }
                #endif

                if let busyText {
                    Label(busyText, systemImage: "hourglass")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.6))
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                Divider()
                    .overlay(Theme.cardBorder)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)

                actionRow
            }
            .padding(.bottom, 20)
        }
        .frame(maxHeight: .infinity)
    }

    private var macDetailColumn: some View {
        VStack(spacing: 0) {
            sectionPicker
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)

            if editing {
                // 裁剪编辑：用右栏整宽，波形看得清
                ScrollView {
                    VStack(spacing: 10) {
                        waveformEditorPanel
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
            } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        switch playerSection {
                        case 0:
                            VStack(spacing: 10) {
                                languageRow
                                if !markers.isEmpty { markerChips }
                                if !markers.isEmpty && markerSelectionMode { markerBatchBar }
                                if !markers.isEmpty { markerTimelineForMac }
                                if !transcript.isEmpty { transcriptPanel }
                                if !transcript.isEmpty { findPanel.id("findPanel") }
                            }
                            .glassGroup(id: "pgTranscriptMac", namespace: glassNS)
                        case 1:
                            VStack(spacing: 10) {
                                moodRow
                                summaryTemplateBar
                                if summary != nil { summaryPanel }
                                if !transcript.isEmpty { aiQAPanel }
                                aiExtraRow
                                if let sentiment { sentimentRow(sentiment) }
                                if let longForm { longFormPanel(longForm) }
                            }
                            .glassGroup(id: "pgAIMac", namespace: glassNS)
                        case 2:
                            VStack(spacing: 10) {
                                notesPanel
                                statsCard
                                if let quality { qualityRow(quality) }
                            }
                            .glassGroup(id: "pgDetailMac", namespace: glassNS)
                        default:
                            VStack(spacing: 10) {
                                extraToolsRow
                                abRow
                                clipLibrary
                                documentRow
                                videoExportRow
                            }
                            .glassGroup(id: "pgToolsMac", namespace: glassNS)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .id("macDetailTop")
                }
                .onChange(of: playerSection) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("macDetailTop", anchor: .top)
                    }
                }
            }
            }
        }
    }

    /// 标记时间轴（Mac 右栏复用）
    private var markerTimelineForMac: some View {
        MarkerTimelineView(
            markers: markers,
            duration: totalDuration > 0 ? totalDuration : recording.duration,
            currentTime: currentTime,
            onSeek: { fraction in seek(toFraction: fraction) },
            onSelect: { m in editingMarker = m },
            onMove: { m, newTime in
                store.moveMarker(m, to: newTime, for: recording)
                showToast(String(localized: "标记已移到 \(formatDuration(newTime))"))
                Haptics.impact()
            },
            onToggleSelect: { m in
                if selectedMarkerIDs.contains(m.id) {
                    selectedMarkerIDs.remove(m.id)
                } else {
                    selectedMarkerIDs.insert(m.id)
                }
                Haptics.impact()
            },
            selectionMode: markerSelectionMode,
            selectedIDs: selectedMarkerIDs,
            glassNamespace: glassNS
        )
        .id("markerTimeline")
    }
    #endif

    // MARK: - 内容分段
    private var sectionPicker: some View {
        let sections: [(String, String)] = [
            ("转写", "text.alignleft"), ("AI", "sparkles"),
            ("详情", "note.text"), ("工具", "wrench.and.screwdriver")
        ]
        return HStack(spacing: 4) {
            ForEach(Array(sections.enumerated()), id: \.offset) { idx, s in
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { playerSection = idx }
                    Haptics.impact()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: s.1).font(.system(size: 11, weight: .semibold))
                        Text(LocalizedStringKey(s.0)).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(playerSection == idx ? theme.accent : Theme.text(0.65))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background {
                        if playerSection == idx {
                            Capsule()
                                .fill(theme.accent.opacity(0.14))
                                .overlay(
                                    Capsule().strokeBorder(theme.accent.opacity(0.22), lineWidth: 1)
                                )
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(s.0)面板")
                .accessibilityAddTraits(playerSection == idx ? [.isSelected, .isButton] : [.isButton])
            }
        }
        .padding(5)
        .background {
            Capsule()
                .fill(Theme.surface(0.045))
                .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
        }
        .glassGroup(id: "playerBar", namespace: glassNS)
        .padding(.horizontal, 24)
    }

    // MARK: - 顶部
    private var topBar: some View {
        HStack {
            Button {
                engine.shutdown()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.icon())
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .a11y("返回", hint: "关闭播放页")

            Spacer()

            Button {
                exportVideo()
            } label: {
                Image(systemName: "film")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.icon())
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(exportingVideo)
            .opacity(exportingVideo ? 0.5 : 1)
            .help("导出字幕视频")
            .a11y("导出视频", hint: "生成波形加字幕的视频")

            Button {
                shareCard()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.icon())
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("生成分享卡片")
            .a11y("分享卡片", hint: "生成分享图片")

            Text(recording.url.pathExtension.uppercased())
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Theme.surface(0.06), in: Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }

    private var titleBlock: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text(recording.title)
                    .font(.scaled(20, weight: .semibold))
                    .foregroundStyle(Theme.text())
                    .lineLimit(1)
                Button {
                    autoTitle()
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.5))
                }
                .buttonStyle(.plain)
                .help("用转写关键词自动命名")
            }
            .padding(.horizontal, 24)
            Text("\(formatDuration(totalDuration)) · \(recording.sizeText) · \(recording.url.pathExtension.uppercased())")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.45))
        }
        .padding(.top, 4)
    }

    private var waveformBlock: some View {
        Group {
            if analyzer.isAnalyzing {
                ProgressView().controlSize(.small).frame(height: 130)
            } else {
                WaveformProgressView(
                    bars: analyzer.bars,
                    progress: totalDuration > 0 ? min(1, currentTime / totalDuration) : 0,
                    duration: totalDuration,
                    markers: markers,
                    selection: editing ? (trimStart...max(trimStart + 0.001, trimEnd)) : nil,
                    abRange: editing ? nil : abFractionRange,
                    chapters: editing ? [] : chapters
                ) { fraction in
                    seek(toFraction: fraction)
                } onMarkerTap: { m in
                    editingMarker = m
                }
                .frame(height: 130)
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .glass(radius: 22)
            }
        }
        .padding(.horizontal, 24)
    }

    private var timeRow: some View {
        HStack {
            Text(formatDuration(currentTime))
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.text())
            Spacer()
            Text(formatDuration(totalDuration))
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.45))
        }
        .padding(.horizontal, 40)
    }

    private var controls: some View {
        HStack(spacing: 34) {
            circleButton(icon: "gobackward.15", size: 46) { skip(-15) }
            playButton
            circleButton(icon: "goforward.15", size: 46) { skip(15) }
        }
    }

    private var playButton: some View {
        Button { togglePlay() } label: {
            ZStack {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 60, height: 60)

                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: engine.isPlaying ? 0 : 2)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .help("空格播放/暂停")
        .accessibilityLabel(engine.isPlaying ? "暂停" : "播放")
        .accessibilityAddTraits(.isButton)
    }

    private var optionsRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                    Button {
                        rate = Float(value)
                        if engine.isPlaying { engine.play(rate: rate, pitch: pitch) }
                    } label: {
                        if abs(Double(rate) - value) < 0.001 {
                            Label(formattedRate(value), systemImage: "checkmark")
                        } else {
                            Text(formattedRate(value))
                        }
                    }
                }
            } label: {
                pill(icon: "speedometer", text: formattedRate(Double(rate)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button { loop.toggle() } label: {
                pill(icon: "repeat", text: "循环", highlighted: loop)
            }
            .buttonStyle(.plain)

            Menu {
                ForEach(voices, id: \.0) { voice in
                    Button {
                        pitch = voice.1
                        if engine.isPlaying {
                            engine.play(rate: rate, pitch: pitch)
                        }
                    } label: {
                        if abs(pitch - voice.1) < 1 {
                            Label(voice.0, systemImage: "checkmark")
                        } else {
                            Text(voice.0)
                        }
                    }
                }
            } label: {
                pill(icon: "waveform.path", text: voiceName)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var voices: [(String, Float)] {
        [("原声", 0), ("小猫音", 520), ("松鼠音", 900), ("低沉男声", -350), ("机器人", 1200)]
    }

    private var voiceName: String {
        switch pitch {
        case 520: return String(localized: "小猫音")
        case 900: return String(localized: "松鼠音")
        case -350: return String(localized: "低沉")
        case 1200: return String(localized: "机器人")
        default: return "原声"
        }
    }

    // MARK: - 操作
    private var speakerCount: Int {
        Set(segments.compactMap { $0.speaker }).count
    }

    private var actionRow: some View {
        VStack(spacing: 14) {
            actionSection("文字与结构") {
                actionRowButton(icon: "text.quote",
                                title: transcript.isEmpty ? "转写文字" : "重新转写",
                                detail: transcript.isEmpty ? "未转写" : "\(transcript.count) 字") {
                    startTranscribe()
                }
                actionRowButton(icon: "sparkles",
                                title: summary == nil ? "生成纪要" : "重新生成纪要",
                                detail: summary == nil ? "未生成" : "已生成",
                                highlighted: summary != nil) {
                    generateSummary()
                }
                actionRowButton(icon: "person.2",
                                title: "自动分人",
                                detail: speakerCount > 0 ? "\(speakerCount) 人" : "未分人",
                                highlighted: speakerCount > 0) {
                    autoAssignSpeakers()
                }
                actionRowButton(icon: "list.number",
                                title: "检测章节",
                                detail: chapters.isEmpty ? "未检测" : "\(chapters.count) 章",
                                highlighted: !chapters.isEmpty,
                                last: true) {
                    detectChapters()
                }
            }

            actionSection("音频处理") {
                actionRowButton(icon: editing ? "xmark" : "scissors",
                                title: editing ? "退出裁剪" : "裁剪片段",
                                highlighted: editing) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        editing.toggle()
                        if editing {
                            trimStart = 0
                            trimEnd = 1
                        }
                    }
                }
                actionRowButton(icon: "waveform.badge.magnifyingglass", title: "标准化音量") {
                    normalizeAudio()
                }
                actionRowButton(icon: "scissors.badge.ellipsis", title: "跳剪静音") {
                    jumpCut()
                }
                actionRowButton(icon: "waveform.badge.plus", title: "智能增强", last: true) {
                    enhanceAudio()
                }
            }
        }
        .padding(.horizontal, 24)
    }

    /// 操作分组：标题 + 一张实心卡片，行与行之间只用发丝线
    private func actionSection<Content: View>(_ title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.text(0.35))
                .padding(.leading, 2)
            VStack(spacing: 0) {
                content()
            }
            .glass(radius: 12)
        }
    }

    private func actionRowButton(icon: String, title: String,
                                 detail: LocalizedStringKey? = nil, highlighted: Bool = false,
                                 last: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text(0.5))
                    .frame(width: 18)
                Text(LocalizedStringKey(title))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text())
                Spacer(minLength: 8)
                if let detail {
                    HStack(spacing: 5) {
                        if highlighted {
                            Circle()
                                .fill(theme.accent)
                                .frame(width: 4, height: 4)
                        }
                        Text(detail)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.4))
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last {
                    Rectangle()
                        .fill(Theme.cardBorder)
                        .frame(height: 1)
                        .padding(.leading, 42)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
    }

    private var waveformEditorPanel: some View {
        WaveformEditorView(
            url: recording.url,
            duration: totalDuration > 0 ? totalDuration : recording.duration,
            model: waveformEditorModel
        ) { out in
            store.replaceFile(of: recording, withTempURL: out)
            dismiss()
        }
        .padding(.horizontal, 20)
        .onChange(of: editing) { _, isEditing in
            if isEditing && waveformEditorModel.bars.isEmpty {
                waveformEditorModel.analyze(url: recording.url)
            }
        }
    }

    private var markerChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("标记（\(markers.count)）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                // 多选按钮
                Button {
                    markerSelectionMode.toggle()
                    if !markerSelectionMode { selectedMarkerIDs.removeAll() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: markerSelectionMode ? "checkmark.circle.fill" : "checklist")
                            .font(.system(size: 10, weight: .semibold))
                        Text(markerSelectionMode ? String(localized: "完成") : String(localized: "多选"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(markerSelectionMode ? Color.white : Theme.text(0.6))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(markerSelectionMode ? theme.accent : Theme.surface(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(String(localized: "批量选择标记"))

                // 撤销（批量操作后常驻，直到退出多选或被新操作覆盖）
                if undoStack.canUndo, !markerSelectionMode {
                    Button {
                        if let popped = undoStack.popSnapshot() {
                            if !popped.markers.isEmpty {
                                restoreMarkers(popped.markers, recordingID: popped.recordingID)
                            }
                            for r in popped.renames { store.restoreSpeakerRenames(r) }
                            showToast(String(localized: "已撤销「\(popped.title)」"))
                            Haptics.impact()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10, weight: .semibold))
                            Text(String(localized: "撤销"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(theme.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "撤销上一步批量操作"))

                    // 撤销历史面板
                    Button {
                        showUndoHistory = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(theme.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "查看撤销历史"))
                }
                // 分组筛选
                if !markerGroupOptions.isEmpty {
                    Menu {
                        Button {
                            markerGroupFilter = ""
                        } label: {
                            Label(String(localized: "全部分组"), systemImage: markerGroupFilter.isEmpty ? "checkmark" : "line.3.horizontal.decrease.circle")
                        }
                        Divider()
                        ForEach(markerGroupOptions, id: \.self) { g in
                            Button {
                                markerGroupFilter = g
                            } label: {
                                Label(g, systemImage: markerGroupFilter == g ? "checkmark" : "circle")
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .font(.system(size: 9, weight: .semibold))
                            Text(markerGroupFilter.isEmpty ? String(localized: "筛选") : markerGroupFilter)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(markerGroupFilter.isEmpty ? Theme.text(0.6) : theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((markerGroupFilter.isEmpty ? Theme.surface(0.07) : theme.accent.opacity(0.12)), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            FlowRow(spacing: 6) {
                ForEach(filteredMarkers) { m in
                    let on = selectedMarkerIDs.contains(m.id)
                    MarkerChip(
                        marker: m,
                        color: markerColor(m),
                        selected: on,
                        selectionMode: markerSelectionMode,
                        onTap: {
                            if markerSelectionMode {
                                if on { selectedMarkerIDs.remove(m.id) }
                                else { selectedMarkerIDs.insert(m.id) }
                                Haptics.impact()
                            } else {
                                seek(toFraction: totalDuration > 0 ? m.time / totalDuration : 0)
                            }
                        },
                        onEdit: { editingMarker = m },
                        onDelete: {
                            store.removeMarker(m, for: recording)
                        }
                    )
                }
            }
            if filteredMarkers.isEmpty && !markers.isEmpty {
                Text(String(localized: "该分组下暂无标记"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.35))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 18, unionID: "markerChips", namespace: glassNS)
        .padding(.horizontal, 24)
        .id("markerChips")
        .sheet(item: $editingMarker) { m in
            MarkerEditorSheet(marker: m, groups: groupStore.groups) { updated in
                store.updateMarker(updated, for: recording)
            }
        }
    }

    /// 当前录音里出现过的分组
    private var markerGroupOptions: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for m in markers where !m.group.isEmpty && !seen.contains(m.group) {
            seen.insert(m.group)
            out.append(m.group)
        }
        return out
    }

    /// 按分组筛选后的标记
    private var filteredMarkers: [RecordingMarker] {
        markerGroupFilter.isEmpty ? markers : markers.filter { $0.group == markerGroupFilter }
    }

    /// 标记颜色：分组色优先，其次自定义色，最后主题色
    private func markerColor(_ marker: RecordingMarker) -> Color {
        if marker.colorIndex >= 0 { return MarkerPalette.color(at: marker.colorIndex) }
        let gi = groupStore.colorIndex(of: marker.group)
        if gi >= 0 { return MarkerPalette.color(at: gi) }
        return theme.accent
    }

    /// 标记分组管理面板（多选时显示）
    private var markerBatchBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "已选 \(selectedMarkerIDs.count) 个标记"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.7))
                Spacer()
                Button {
                    selectedMarkerIDs.removeAll()
                    markerSelectionMode = false
                } label: {
                    Text(String(localized: "取消"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.55))
                }
                .buttonStyle(.plain)
            }

            // 批量改分组
            FlowRow(spacing: 6) {
                ForEach(groupStore.groups) { g in
                    Button {
                        applyBatchGroup(g.name)
                    } label: {
                        HStack(spacing: 3) {
                            Circle().fill(MarkerPalette.color(at: g.colorIndex)).frame(width: 6, height: 6)
                            Text(g.name).font(.system(size: 11))
                        }
                        .foregroundStyle(Theme.text(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.surface(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // 批量改颜色 + 删除
            HStack(spacing: 8) {
                Menu {
                    ForEach(Array(MarkerPalette.names.enumerated()), id: \.offset) { idx, name in
                        Button {
                            applyBatchColor(idx)
                        } label: {
                            Label(name, systemImage: "circle.fill")
                        }
                    }
                } label: {
                    Label(String(localized: "改颜色"), systemImage: "paintpalette")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(theme.accent.opacity(0.12), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                Button {
                    deleteSelectedMarkers()
                } label: {
                    Label(String(localized: "删除"), systemImage: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.red.opacity(0.85))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                // 撤销
                if UndoStack.shared.canUndo {
                    Button {
                        if let popped = undoStack.popSnapshot() {
                            if !popped.markers.isEmpty {
                                restoreMarkers(popped.markers, recordingID: popped.recordingID)
                            }
                            for r in popped.renames { store.restoreSpeakerRenames(r) }
                            showToast(String(localized: "已撤销「\(popped.title)」"))
                            Haptics.impact()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 9, weight: .semibold))
                            Text(String(localized: "撤销"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Theme.text(0.6))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.surface(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "撤销上一步批量操作"))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glass(radius: 18, unionID: "markerBatchBar", namespace: glassNS)
        .padding(.horizontal, 24)
    }

    /// 还原一组标记快照（撤销用）
    ///
    /// 快照里的标记若还存在 → 改回原字段；已不存在 → 重新添加。
    private func restoreMarkers(_ snapshot: [RecordingMarker], recordingID: UUID? = nil) {
        // 快照属于别的录音 → 交给 store 按录音还原
        if let recordingID, recordingID != recording.id {
            store.restoreMarkers(snapshot, recordingID: recordingID)
            return
        }
        let currentIDs = Set(markers.map(\.id))
        for m in snapshot {
            if currentIDs.contains(m.id) {
                store.updateMarker(m, for: recording)
            } else {
                store.addMarker(m, for: recording)
            }
        }
    }

    /// 批量把选中的标记归入某分组
    private func applyBatchGroup(_ groupName: String) {
        let ids = selectedMarkerIDs
        let targets = markers.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        // 先记快照，便于撤销
        let snapshot = targets
        let count = targets.count
        for m in targets {
            var updated = m
            updated.group = groupName
            store.updateMarker(updated, for: recording)
        }
        UndoStack.shared.push(title: String(localized: "批量归组"), markers: snapshot, recordingID: recording.id, group: recording.title)
        selectedMarkerIDs.removeAll()
        markerSelectionMode = false
        showToast(String(localized: "已把 \(count) 个标记归入「\(groupName)」"))
    }

    /// 批量改颜色
    private func applyBatchColor(_ colorIndex: Int) {
        let ids = selectedMarkerIDs
        let targets = markers.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        let snapshot = targets
        let count = targets.count
        for m in targets {
            var updated = m
            updated.colorIndex = colorIndex
            store.updateMarker(updated, for: recording)
        }
        UndoStack.shared.push(title: String(localized: "批量改色"), markers: snapshot, recordingID: recording.id, group: recording.title)
        selectedMarkerIDs.removeAll()
        markerSelectionMode = false
        showToast(String(localized: "已修改 \(count) 个标记颜色"))
    }

    /// 批量删除
    private func deleteSelectedMarkers() {
        let ids = selectedMarkerIDs
        let targets = markers.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        let snapshot = targets
        let count = targets.count
        for m in targets {
            store.removeMarker(m, for: recording)
        }
        UndoStack.shared.push(title: String(localized: "批量删除"), markers: snapshot, recordingID: recording.id, group: recording.title)
        selectedMarkerIDs.removeAll()
        markerSelectionMode = false
        showToast(String(localized: "已删除 \(count) 个标记"))
    }

    private var transcriptPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("转写文本", systemImage: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                #if os(macOS)
                if !segments.isEmpty && !editingTranscript {
                    Text("↑↓ 选句 · ↵ 编辑 · ⇥ 下一句 · ⌘⌫ 删除")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.text(0.25))
                }
                #endif
                Button {
                    if editingTranscript {
                        store.setTranscript(transcript, segments: segments, for: recording)
                        showToast(String(localized: "转写已保存"))
                    }
                    withAnimation(.easeOut(duration: 0.2)) { editingTranscript.toggle() }
                } label: {
                    Label(editingTranscript ? "完成" : "编辑", systemImage: editingTranscript ? "checkmark" : "pencil")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.accent.opacity(0.9))
                }
                .buttonStyle(.plain)
                Button {
                    autoAssignSpeakers()
                } label: {
                    Label("自动分人", systemImage: "person.2")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.6))
                }
                .buttonStyle(.plain)
                Button {
                    copyToPasteboard(transcript)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.6))
                }
                .buttonStyle(.plain)
            }

            if editingTranscript {
                TextEditor(text: $transcript)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text())
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 140)
                    .padding(8)
                    .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            } else if segments.isEmpty {
                Text(transcript)
                    .font(.scaled(12))
                    .foregroundStyle(Theme.text(0.85))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(segments) { seg in
                        segmentRow(seg)
                            .id("seg-\(seg.id)")
                        if seg.id != segments.last?.id {
                            Divider().overlay(Theme.surface(0.05))
                        }
                    }
                }
                .padding(.vertical, 4)
                .glass(radius: 16, highlight: 0.6, shadowOpacity: 0.2, unionID: "transcriptPanel", namespace: glassNS)
                #if os(macOS)
                .onKeyPress(.upArrow) {
                    moveSegmentSelection(-1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    moveSegmentSelection(1)
                    return .handled
                }
                .onKeyPress(.return) {
                    if editingSegmentID == nil { beginEditingFocusedSegment() }
                    return .handled
                }
                .onKeyPress(.tab) {
                    editNextSegment()
                    return .handled
                }
                .onKeyPress(.escape) {
                    if editingSegmentID != nil { endSegmentEdit() }
                    focusedSegmentID = nil
                    return .handled
                }
                .onKeyPress(.delete, phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    deleteFocusedSegment()
                    return .handled
                }
                #endif
            }
        }
        .padding(.horizontal, 20)
    }

    /// 当前要高亮的原文（句级引用跳转用）
    @State private var highlightedPhrase: String = ""
    /// 包含高亮句的分段 id（用于滚动定位）
    @State private var highlightedSegmentID: String?
    /// 高亮剩余时间（秒）—— 到时自动淡出
    @State private var highlightFadeTask: Task<Void, Never>?
    /// 额外的高亮短语（多句连续高亮：一次高亮多句）
    @State private var extraHighlightPhrases: [String] = []

    /// 把分段文本渲染为带高亮的富文本
    ///
    /// 高亮命中的是「高亮词在分段内的位置」，
    /// 这样即使分段里有多个相同句子，也能定位到正确的那一句。
    ///
    /// 句子跨多个分段时（转写切分点落在句子中间）：
    /// 用「段落滑窗」找出高亮句在全文中的位置，再把每个分段与该位置求交集，
    /// 因此高亮可以连续跨过段落边界。
    private func highlightedText(_ text: String, segmentID: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard !highlightedPhrase.isEmpty, !text.isEmpty else { return attributed }

        // 本段落在高亮区间内的字符范围（可能多段 → 多句连续高亮）
        let ranges = highlightRangesInSegment(text, segmentID: segmentID)
        guard !ranges.isEmpty else { return attributed }

        // 用 String 索引定位（AttributedString 的 index 没有 offsetBy）
        let plain = String(attributed.characters)
        for (start, end) in ranges {
            guard start < end, end <= plain.count else { continue }
            let lower = plain.index(plain.startIndex, offsetBy: start)
            let upper = plain.index(plain.startIndex, offsetBy: end)
            let snippet = String(plain[lower..<upper])
            guard let r = attributed.range(of: snippet) else { continue }
            attributed[r].backgroundColor = theme.accent.opacity(0.22)
            attributed[r].foregroundColor = Theme.text()
        }
        return attributed
    }

    /// 所有要���亮的短语（主高亮 + 额外多句高亮）
    private var allHighlightPhrases: [String] {
        var out: [String] = []
        if !highlightedPhrase.isEmpty { out.append(highlightedPhrase) }
        out.append(contentsOf: extraHighlightPhrases.filter { !$0.isEmpty })
        return out
    }

    /// 全文（段文本直接拼接 —— 转写分段是连续切分，中间没有分隔符）
    private var transcriptFullText: String {
        segments.map(\.text).joined()
    }

    /// 某段在全文中的起始偏移
    private func segmentOffset(_ segmentID: String) -> Int {
        var offset = 0
        for seg in segments {
            if seg.id == segmentID { break }
            offset += seg.text.count
        }
        return offset
    }

    /// 高亮短语在某个分段内的字符区间集合（支持多句 → 多个区间）
    private func highlightRangesInSegment(_ text: String, segmentID: String) -> [(Int, Int)] {
        let full = transcriptFullText
        let offset = segmentOffset(segmentID)
        var out: [(Int, Int)] = []
        for phrase in allHighlightPhrases {
            var searchStart = full.startIndex
            while let r = full.range(of: phrase, range: searchStart..<full.endIndex) {
                let gStart = full.distance(from: full.startIndex, to: r.lowerBound)
                let gEnd = full.distance(from: full.startIndex, to: r.upperBound)
                let sStart = max(0, gStart - offset)
                let sEnd = min(text.count, gEnd - offset)
                if sEnd > sStart { out.append((sStart, sEnd)) }
                searchStart = r.upperBound
                if searchStart >= full.endIndex { break }
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }

    /// 设置高亮目标（句级引用跳转）
    private func applyHighlight(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        highlightedPhrase = text
        highlightFadeTask?.cancel()
        highlightFadeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if !Task.isCancelled {
                // 主句与额外多句一起淡出，避免残留高亮
                withAnimation(.easeOut(duration: 0.6)) {
                    highlightedPhrase = ""
                    extraHighlightPhrases = []
                }
            }
        }
    }

    /// 单条转写分段行：内联编辑 + 重听定位 + 播放高亮
    private func segmentRow(_ seg: TranscriptSegment) -> some View {
        let isActive = activeSegmentID == seg.id
        let isEditing = editingSegmentID == seg.id
        let isFocused = focusedSegmentID == seg.id
        return HStack(alignment: .top, spacing: 8) {
            // 时间戳：点击 = 重听定位（跳到该段播放）
            Button {
                seekToSegment(seg)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 7, weight: .bold))
                    Text(formatDuration(seg.time))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle((isActive || isFocused) ? theme.accent : Theme.shadeBase.opacity(0.9))
                .frame(width: 56, alignment: .leading)
                .padding(.top, 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "从这里重听"))

            VStack(alignment: .leading, spacing: 5) {
                if isEditing {
                    // 内联编辑：单段直接改，改完自动同步全文
                    TextField("", text: Binding(
                        get: { seg.text },
                        set: { newValue in
                            guard let i = segments.firstIndex(where: { $0.id == seg.id }) else { return }
                            segments[i].text = newValue
                            syncTranscriptFromSegments()
                        }
                    ), axis: .vertical)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.9))
                    .textFieldStyle(.plain)
                    .lineLimit(1...8)
                    .padding(6)
                    .background(theme.accent.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(theme.accent.opacity(0.35), lineWidth: 1)
                    )
                    .focused($focusedSegmentID, equals: seg.id)
                    .onSubmit { endSegmentEdit() }
                } else {
                    Text(highlightedText(seg.text, segmentID: seg.id))
                        .font(.system(size: 12))
                        .foregroundStyle(isActive ? Theme.text() : Theme.text(0.85))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(alignment: .leading) {
                            if isFocused && !isEditing {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(theme.accent.opacity(0.07))
                                    .padding(.horizontal, -6)
                                    .padding(.vertical, -3)
                            }
                        }
                }

                HStack(spacing: 6) {
                    Button {
                        cycleSpeaker(seg)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 8))
                            Text(seg.speaker ?? "标个说话人")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(seg.speaker.map { speakerColor($0) } ?? Theme.surface(0.4))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            (seg.speaker.map { speakerColor($0).opacity(0.16) } ?? Theme.surface(0.06)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .onLongPressGesture {
                        if let name = seg.speaker {
                            renameTarget = name
                            renameText = name
                        }
                    }
                    .help(String(localized: "点按切换说话人，长按重命名"))

                    // 内联编辑入口
                    Button {
                        editingSegmentID = isEditing ? nil : seg.id
                        focusedSegmentID = isEditing ? nil : seg.id
                    } label: {
                        Image(systemName: isEditing ? "checkmark" : "pencil")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(isEditing ? theme.accent : Theme.surface(0.35))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "编辑这一段"))

                    // 段落结构操作：合并下一段 / 拆分 / 删除
                    Menu {
                        Button {
                            mergeWithNext(seg)
                        } label: {
                            Label(String(localized: "与下一段合并"), systemImage: "arrow.down.merge")
                        }
                        .disabled(!hasNextAfter(seg))

                        Button {
                            splitSegment(seg)
                        } label: {
                            Label(String(localized: "按标点拆分"), systemImage: "scissors")
                        }

                        if let name = seg.speaker {
                            Button {
                                renameTarget = name
                                renameText = name
                            } label: {
                                Label(String(localized: "重命名说话人"), systemImage: "person.text.rectangle")
                            }
                        }

                        Divider()

                        Button(role: .destructive) {
                            deleteSegment(seg)
                        } label: {
                            Label(String(localized: "删除这一段"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.surface(0.35))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(String(localized: "段落操作"))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .background(isActive ? theme.accent.opacity(0.08) : .clear)
        .onTapGesture {
            // 非编辑态点击段落 = 重听定位
            guard !isEditing else { return }
            seekToSegment(seg)
        }
    }

    /// 重听定位：跳到该段起点并播放
    private func seekToSegment(_ seg: TranscriptSegment) {
        seek(toFraction: totalDuration > 0 ? seg.time / totalDuration : 0)
        if !engine.isPlaying { togglePlay() }
    }

    // MARK: - 段落合并 / 拆分 / 删除

    private func indexOf(_ seg: TranscriptSegment) -> Int? {
        segments.firstIndex(where: { $0.id == seg.id })
    }

    private func hasNextAfter(_ seg: TranscriptSegment) -> Bool {
        guard let i = indexOf(seg) else { return false }
        return i + 1 < segments.count
    }

    /// 与下一段合并（时间戳取当前段，文本拼接，说话人保持当前段）
    private func mergeWithNext(_ seg: TranscriptSegment) {
        guard let i = indexOf(seg), i + 1 < segments.count else { return }
        let next = segments[i + 1]
        // 用空格连接，避免两段结尾/开头没有分隔导致粘连
        let merged = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            + " "
            + next.text.trimmingCharacters(in: .whitespacesAndNewlines)
        segments[i] = TranscriptSegment(time: seg.time, text: merged, speaker: seg.speaker)
        segments.remove(at: i + 1)
        afterSegmentChange()
    }

    /// 按标点拆分：把长句按逗号/句号等切开，时间戳按字符比例分配
    private func splitSegment(_ seg: TranscriptSegment) {
        guard let i = indexOf(seg) else { return }
        let parts = Self.splitByPunctuation(seg.text)
        guard parts.count > 1 else {
            showToast(String(localized: "这一段没有可拆分的标点"))
            return
        }
        // 该段时长：到下一段开始，或按字数估算
        let end = (i + 1 < segments.count) ? segments[i + 1].time : seg.time + Double(seg.text.count) * 0.25
        let span = max(0.5, end - seg.time)
        let totalChars = max(1, seg.text.count)

        var newSegments: [TranscriptSegment] = []
        var offset = 0
        for part in parts {
            let t = seg.time + span * (Double(offset) / Double(totalChars))
            newSegments.append(TranscriptSegment(time: t, text: part, speaker: seg.speaker))
            offset += part.count
        }
        segments.replaceSubrange(i...i, with: newSegments)
        afterSegmentChange()
        showToast(String(localized: "已拆分为 \(parts.count) 段"))
    }

    private func deleteSegment(_ seg: TranscriptSegment) {
        guard let i = indexOf(seg) else { return }
        segments.remove(at: i)
        afterSegmentChange()
    }

    /// 段落变更后：同步全文 + 持久化
    private func afterSegmentChange() {
        syncTranscriptFromSegments()
        store.setTranscript(transcript, segments: segments, for: recording)
    }

    /// 按中文标点拆分（保留标点），并去掉空段
    static func splitByPunctuation(_ text: String) -> [String] {        let separators: Set<Character> = [",", "，", "。", "！", "？", "；", ";", "、", "\n"]
        var parts: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if separators.contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        // 只有一段说明没得拆
        return parts.count >= 1 ? parts : [text]
    }

    /// 内联编辑结束后保存
    // MARK: - 转写键盘流

    /// ↑/↓ 在分段间移动；回车进入编辑；Esc 退出
    private func moveSegmentSelection(_ delta: Int) {
        guard !segments.isEmpty else { return }
        let current = focusedSegmentID ?? editingSegmentID
        let index = current.flatMap { id in segments.firstIndex { $0.id == id } } ?? -1
        let next = min(max(0, index + delta), segments.count - 1)
        focusedSegmentID = segments[next].id
        seekToSegment(segments[next])
    }

    /// 进入当前段的编辑态；没有焦点时从第一段开始
    private func beginEditingFocusedSegment() {
        guard !segments.isEmpty else { return }
        let id = focusedSegmentID ?? segments[0].id
        editingSegmentID = id
        focusedSegmentID = id
    }

    /// Tab：结束当前段编辑，跳到下一段并继续编辑
    private func editNextSegment() {
        guard !segments.isEmpty else { return }
        let current = editingSegmentID ?? focusedSegmentID
        let index = current.flatMap { id in segments.firstIndex { $0.id == id } } ?? -1
        let next = index + 1
        guard next < segments.count else {
            endSegmentEdit()
            return
        }
        syncTranscriptFromSegments()
        store.setTranscript(transcript, segments: segments, for: recording)
        editingSegmentID = segments[next].id
        focusedSegmentID = segments[next].id
        seekToSegment(segments[next])
    }

    /// ⌘⌫：删除当前分段
    private func deleteFocusedSegment() {
        let id = focusedSegmentID ?? editingSegmentID
        guard let id, let seg = segments.first(where: { $0.id == id }) else { return }
        deleteSegment(seg)
    }

    private func endSegmentEdit() {
        editingSegmentID = nil
        focusedSegmentID = nil
        syncTranscriptFromSegments()
        store.setTranscript(transcript, segments: segments, for: recording)
    }

    /// 分段改动后同步全文（按行拼接，与分段一致）
    private func syncTranscriptFromSegments() {
        transcript = segments.map(\.text).joined(separator: "\n")
    }

    /// 当前播放位置对应的分段（用于高亮）
    private var activeSegmentID: String? {
        guard !segments.isEmpty else { return nil }
        var found: TranscriptSegment?
        for seg in segments where seg.time <= currentTime + 0.05 {
            found = seg
        }
        return found?.id
    }

    private var moodRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("这条录音的心情")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.45))
            HStack(spacing: 8) {
                ForEach(["😀", "😌", "🤔", "🔥", "😢"], id: \.self) { emoji in
                    Button {
                        setMood(emoji)
                    } label: {
                        Text(emoji)
                            .font(.system(size: 18))
                            .frame(width: 34, height: 34)
                            .background(
                                mood == emoji ? theme.accent.opacity(0.25) : Theme.surface(0.06),
                                in: Circle()
                            )
                            .overlay(
                                Circle().strokeBorder(
                                    mood == emoji ? theme.accent.opacity(0.6) : Color.clear,
                                    lineWidth: 1
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    setMood(nil)
                } label: {
                    Text("清除")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Theme.surface(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 18, unionID: "moodRow", namespace: glassNS)
        .padding(.horizontal, 24)
    }

    private var statsCard: some View {
        Group {
            if let stats = SpeechStats.compute(segments: segments, totalDuration: totalDuration) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("有趣小统计")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.45))

                    HStack(spacing: 8) {
                        statCell(value: "\(Int(stats.wordsPerMinute))", unit: "字/分钟 语速")
                        statCell(value: String(format: "%d%%", Int(stats.speechRatio * 100)), unit: "说话占比")
                        statCell(value: "\(stats.charCount)", unit: "总字数")
                    }

                    if !stats.goldLine.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.shadeBright)
                            Text("金句：「\(stats.goldLine)」")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text(0.75))
                                .lineLimit(2)
                        }
                    }
                }
                .padding(14)
                .padding(.horizontal, 20)
            }
        }
        .glass(radius: 18, unionID: "statsCard", namespace: glassNS)
    }

    private func statCell(value: String, unit: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text())
            Text(LocalizedStringKey(unit))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.text(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func setMood(_ value: String?) {
        withAnimation(.easeOut(duration: 0.15)) { mood = value }
        store.setMood(value, for: recording)
    }

    // MARK: - 导出波形+字幕视频
    private func exportVideo() {
        guard !exportingVideo else { return }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(recording.baseName)-字幕视频.mp4")
        let fmt = videoFormat
        let style = videoStyle
        let accent = theme.accent
        let meta = videoMeta
        let includeIntro = videoIntro
        let includeOutro = videoOutro
        exportingVideo = true
        busyText = String(format: String(localized: "正在导出视频… %lld%%"), 0)
        errorText = nil

        Task {
            defer {
                exportingVideo = false
                busyText = nil
            }
            do {
                try await VideoExporter.export(
                    url: recording.url,
                    bars: analyzer.bars,
                    segments: segments,
                    title: recording.title,
                    subtitle: meta,
                    includeIntro: includeIntro,
                    includeOutro: includeOutro,
                    format: fmt,
                    style: style,
                    accent: accent,
                    progress: { p in
                        DispatchQueue.main.async {
                            busyText = String(format: String(localized: "正在导出视频… %lld%%"),
                                              Int(min(1, max(0, p)) * 100))
                        }
                    },
                    to: dest
                )
                shareFile(dest)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    // MARK: - 导出封面

    private var videoMeta: String {
        let duration = totalDuration > 0 ? totalDuration : recording.duration
        let dateText = recording.createdAt.formatted(.dateTime.year().month().day())
        return "\(formatDuration(duration)) · \(dateText)"
    }

    private func exportCover() {
        let coverFormat = VideoExporter.CoverFormat.from(video: videoFormat)
        guard let cg = VideoExporter.coverImage(title: recording.title,
                                                subtitle: videoMeta,
                                                coverFormat: coverFormat,
                                                style: videoStyle,
                                                accent: theme.accent),
              let png = encodePNG(cg) else {
            errorText = String(localized: "封面生成失败")
            return
        }

        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(recording.baseName)-封面.png")
        do {
            try png.write(to: dest)
            shareFile(dest)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func exportAllCovers() {
        var urls: [URL] = []
        for format in VideoExporter.CoverFormat.allCases {
            guard let cg = VideoExporter.coverImage(title: recording.title,
                                                    subtitle: videoMeta,
                                                    coverFormat: format,
                                                    style: videoStyle,
                                                    accent: theme.accent),
                  let png = encodePNG(cg) else {
                errorText = String(localized: "封面生成失败")
                return
            }
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(recording.baseName)-封面-\(format.fileSuffix).png")
            do {
                try png.write(to: dest)
                urls.append(dest)
            } catch {
                errorText = error.localizedDescription
                return
            }
        }
        shareFiles(urls)
    }

    private func encodePNG(_ cg: CGImage) -> Data? {
        #if os(macOS)
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        #else
        return UIImage(cgImage: cg).pngData()
        #endif
    }

    private func shareFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        #if os(iOS)
        let vc = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.windows.first?
            .rootViewController?.present(vc, animated: true)
        #elseif os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting(urls)
        #endif
    }

    // MARK: - 转写语言选择
    private var languageRow: some View {
        HStack {
            Label("转写语言", systemImage: "character.bubble")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.45))
            Spacer()
            Menu {
                ForEach(transcribeLanguages, id: \.self) { lang in
                    Button {
                        transcribeLanguage = lang
                    } label: {
                        if lang == transcribeLanguage {
                            Label(lang.displayName, systemImage: "checkmark")
                        } else {
                            Text(lang.displayName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(transcribeLanguage.displayName)
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Theme.icon())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.surface(0.06), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "languageRow", namespace: glassNS)
    }

    private var transcribeLanguages: [LiveTranscriber.Language] {
        [.auto, .chinese, .english, .japanese, .korean]
    }

    // MARK: - 智能纪要 / 待办 / 说话人
    private func generateSummary() {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorText = String(localized: "请先转写文字，再生成纪要")
            return
        }
        busyText = aiEngine.isAvailable ? String(localized: "AI 正在生成纪要…") : String(localized: "正在生成纪要…")
        Task {
            defer { busyText = nil }
            do {
                let result = try await templateStore.generateSummary(
                    transcript: text,
                    duration: totalDuration > 0 ? totalDuration : recording.duration
                )
                withAnimation(.easeOut(duration: 0.2)) { summary = result }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// 当前模板下「要点」分区的标题
    private var pointsSectionTitle: String {
        templateStore.title(for: .keyPoints, fallback: String(localized: "要点"))
    }

    /// 当前模板下「决策/结论」分区的标题
    private var decisionsSectionTitle: String {
        templateStore.title(for: .decisions, fallback: String(localized: "决策 / 结论"))
    }

    /// 当前模板下「待办」分区的标题
    private var actionsSectionTitle: String {
        templateStore.title(for: .actions, fallback: String(localized: "待办"))
    }

    private func askAI() {
        let q = aiQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        aiBusy = true
        aiAnswer = nil
        Task {
            defer { aiBusy = false }
            do {
                aiAnswer = try await aiEngine.ask(question: q, transcript: transcript)
            } catch {
                aiAnswer = "出错了：\(error.localizedDescription)"
            }
        }
    }

    private var aiQAPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.shadeDeep)
                Text("对录音提问")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.text(0.7))
                if aiEngine.isAvailable {
                    Text("AI")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.text())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Theme.shadeDeep.opacity(0.7), in: Capsule())
                }
                Spacer()
            }

            HStack(spacing: 8) {
                TextField("问点什么…比如「预算结论是什么？」", text: $aiQuestion)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.surface(0.06), in: Capsule())
                    .onSubmit { askAI() }
                Button { askAI() } label: {
                    Image(systemName: aiBusy ? "hourglass" : "arrow.up.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(aiBusy ? Theme.surface(0.3) : theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(aiBusy || aiQuestion.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let answer = aiAnswer {
                Text(answer)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.85))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.shadeDeep.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .glass(radius: 18, unionID: "aiQAPanel", namespace: glassNS)
        .padding(.horizontal, 20)
        .animation(.easeOut(duration: 0.2), value: aiAnswer)
    }

    // MARK: - 文档导出 / AI 长文 / A-B 复读
    private var documentRow: some View {
        HStack(spacing: 8) {
            actionButton(icon: "doc.text", title: "Markdown") { exportMarkdownDoc() }
            actionButton(icon: "doc.richtext", title: "PDF") { exportPDFDoc() }
            Menu {
                Button("逐人发言 Markdown") { exportPerSpeakerDoc() }
                Button("逐人发言 CSV") { exportPerSpeakerCSV() }
                Button("发言汇总 CSV") { exportPerSpeakerSummaryCSV() }
            } label: {
                actionButton(icon: "person.2.square.stack", title: "逐人") {}
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .disabled(!segments.contains(where: { !($0.speaker ?? "").isEmpty }))
            Menu {
                ForEach(LongFormTemplate.allCases) { t in
                    Button { generateLongForm(t) } label: { Label(t.title, systemImage: t.icon) }
                }
                if !customTemplates.items.isEmpty {
                    Divider()
                    ForEach(customTemplates.items) { ct in
                        Button { generateCustom(ct) } label: { Label(ct.name, systemImage: "wand.and.stars") }
                    }
                }
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: longFormBusy ? "hourglass" : "sparkles.doc.on.doc")
                        .font(.system(size: 13, weight: .medium))
                    Text(longFormBusy ? "生成中" : "AI 长文")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Theme.text(0.8))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface(0.055)))
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "documentRow", namespace: glassNS)
    }

    private var videoExportRow: some View {
        HStack(spacing: 8) {
            Button { exportVideo() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "film")
                        .font(.system(size: 13, weight: .medium))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("导出字幕视频")
                            .font(.system(size: 12, weight: .semibold))
                        Text("波形 + 字幕 + 原声")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.35))
                    }
                    Spacer(minLength: 4)
                    Text(videoFormat.title)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text(0.35))
                }
                .foregroundStyle(Theme.text(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.surface(0.055)))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(exportingVideo)
            .opacity(exportingVideo ? 0.5 : 1)

            Menu {
                Section("格式") {
                    ForEach(VideoExporter.Format.allCases) { f in
                        Button {
                            videoFormat = f
                            VideoExporter.Format.current = f
                        } label: {
                            if videoFormat == f {
                                Label(f.title, systemImage: "checkmark")
                            } else {
                                Text(f.title)
                            }
                        }
                    }
                }
                Section("样式") {
                    ForEach(VideoExporter.Style.allCases) { s in
                        Button {
                            videoStyle = s
                            VideoExporter.Style.current = s
                        } label: {
                            if videoStyle == s {
                                Label(s.title, systemImage: "checkmark")
                            } else {
                                Text(s.title)
                            }
                        }
                    }
                }
                Section("片头片尾") {
                    Button {
                        videoIntro.toggle()
                        UserDefaults.standard.set(videoIntro, forKey: "video.intro")
                    } label: {
                        if videoIntro {
                            Label("片头标题卡", systemImage: "checkmark")
                        } else {
                            Text("片头标题卡")
                        }
                    }
                    Button {
                        videoOutro.toggle()
                        UserDefaults.standard.set(videoOutro, forKey: "video.outro")
                    } label: {
                        if videoOutro {
                            Label("片尾品牌页", systemImage: "checkmark")
                        } else {
                            Text("片尾品牌页")
                        }
                    }
                }
                Section("封面") {
                    Button { exportCover() } label: {
                        Label("导出封面 PNG", systemImage: "photo")
                    }
                    Button { exportAllCovers() } label: {
                        Label("导出全部尺寸（3 张）", systemImage: "square.grid.2x2")
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.icon())
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .fill(Theme.surface(0.055)))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 1)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "videoRow", namespace: glassNS)
    }

    private var abRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { setABStart() } label: {
                    Text(abA.map { "A \(formatDuration($0))" } ?? String(localized: "设 A"))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.shadeBright)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.shadeBright.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("把当前播放位置设为 A 点")

                Button { setABEnd() } label: {
                    Text(abB.map { "B \(formatDuration($0))" } ?? String(localized: "设 B"))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(theme.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("把当前播放位置设为 B 点")

                Text(abStatusText)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.42))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                if abA != nil || abB != nil {
                    Button { clearABRange() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.text(0.35))
                    }
                    .buttonStyle(.plain)
                    .help("清除 A-B 选区")
                }
            }

            HStack(spacing: 6) {
                Button { toggleABLoop() } label: {
                    Label(abLoop ? String(localized: "停止复读") : String(localized: "A-B 复读"),
                          systemImage: abLoop ? "pause.fill" : "repeat")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(abLoop ? .white : Theme.text(0.8))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(abLoop ? theme.accent : Theme.surface(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(abRange == nil)
                .opacity(abRange == nil ? 0.45 : 1)
                .help("在 A 点和 B 点之间循环播放")

                Button { beginCreateClip() } label: {
                    Label("收藏片段", systemImage: "bookmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(abRange == nil ? Theme.text(0.3) : Theme.text(0.8))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.surface(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(abRange == nil)
                .opacity(abRange == nil ? 0.45 : 1)
                .help("把当前 A-B 选区收藏为片段")

                Button { exportABSegment() } label: {
                    Label(exportingSegment ? String(localized: "导出中…") : String(localized: "导出片段"),
                          systemImage: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(abRange == nil ? Theme.text(0.3) : theme.accent)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(
                            (abRange == nil ? Theme.surface(0.05) : theme.accent.opacity(0.12)),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .disabled(abRange == nil || exportingSegment)
                .help("只导出 A 到 B 之间的音频")

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glass(radius: 18, unionID: "abRow", namespace: glassNS)
        .padding(.horizontal, 6)
    }

    // MARK: - A-B 片段

    private var abRange: (start: Double, end: Double)? {
        guard let a = abA, let b = abB, b > a + 0.05 else { return nil }
        return (a, b)
    }

    /// 波形上的归一化选区（0...1）
    private var abFractionRange: ClosedRange<Double>? {
        guard let range = abRange, totalDuration > 0 else { return nil }
        let lower = min(1, max(0, range.start / totalDuration))
        let upper = min(1, max(0, range.end / totalDuration))
        return upper - lower > 0.002 ? lower...upper : nil
    }

    private var abStatusText: String {
        if let range = abRange {
            return String(format: String(localized: "片段 %@"), formatDuration(range.end - range.start))
        }
        if abA != nil && abB != nil { return String(localized: "B 需晚于 A") }
        if abA != nil { return String(localized: "再设 B") }
        if abB != nil { return String(localized: "再设 A") }
        return String(localized: "设 A 开始，设 B 结束")
    }

    private func setABStart() {
        cancelClipPreview()
        let t = currentTime
        abA = t
        if let b = abB, b <= t + 0.05 {
            abB = nil
            abLoop = false
            showToast(String(localized: "A 点已过 B，请重新设置 B"))
        }
    }

    private func setABEnd() {
        cancelClipPreview()
        guard let a = abA else {
            // 还没设 A：允许先记下 B，随后再补 A
            abB = currentTime
            return
        }
        guard currentTime > a + 0.05 else {
            showToast(String(localized: "B 必须晚于 A"))
            return
        }
        abB = currentTime
    }

    private func toggleABLoop() {
        cancelClipPreview()
        guard let range = abRange else { return }
        if abLoop {
            abLoop = false
            return
        }
        abLoop = true
        if currentTime < range.start || currentTime >= range.end {
            engine.seek(to: range.start)
            currentTime = range.start
        }
        Haptics.impact()
    }

    private func clearABRange() {
        cancelClipPreview()
        abA = nil
        abB = nil
        abLoop = false
    }

    private func exportABSegment() {
        guard let range = abRange, !exportingSegment else { return }
        let stampStart = abFileStamp(range.start)
        let stampEnd = abFileStamp(range.end)
        let name = "\(recording.baseName)-片段-\(stampStart)-\(stampEnd)"

        #if os(macOS)
        guard let dest = ExportHelper.askAudioDestination(defaultName: name, ext: "m4a") else { return }
        #endif

        exportingSegment = true
        errorText = nil
        let src = recording.url

        Task {
            defer { exportingSegment = false }
            do {
                let tmp = try await AudioEditor.trim(url: src, from: range.start, to: range.end)
                let named = FileManager.default.temporaryDirectory
                    .appendingPathComponent(name)
                    .appendingPathExtension("m4a")
                try? FileManager.default.removeItem(at: named)
                try FileManager.default.moveItem(at: tmp, to: named)

                #if os(macOS)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: named, to: dest)
                ExportHelper.reveal(dest)
                #else
                shareFile(named)
                #endif
                showToast(String(localized: "片段已导出"))
            } catch {
                errorText = error.localizedDescription
                showToast(String(localized: "片段导出失败"))
            }
        }
    }

    private func abFileStamp(_ time: Double) -> String {
        let total = max(0, Int(time.rounded()))
        return String(format: "%02d-%02d", total / 60, total % 60)
    }

    // MARK: - 片段收藏

    private enum ClipPrompt: Equatable {
        case create(start: Double, end: Double)
        case rename(id: UUID)
        case compile(count: Int)

        var title: String {
            switch self {
            case .create: return String(localized: "收藏片段")
            case .rename: return String(localized: "重命名片段")
            case .compile: return String(localized: "合成高光录音")
            }
        }
    }

    private var clipPromptMessage: String {
        guard let prompt = clipPrompt else { return "" }
        switch prompt {
        case .create(let start, let end):
            return String(format: String(localized: "A %@ – B %@ · 共 %@"),
                          formatDuration(start), formatDuration(end), formatDuration(end - start))
        case .rename:
            return String(localized: "给片段起一个方便查找的名字")
        case .compile:
            let total = clips.reduce(0) { $0 + $1.duration }
            return String(format: String(localized: "把 %lld 个收藏片段按时间顺序合成一条新录音，约 %@"),
                          clips.count, formatDuration(total))
        }
    }

    private var clipNamePlaceholder: String {
        if case .compile = clipPrompt { return String(localized: "录音标题") }
        return String(localized: "片段名称")
    }

    private var clipLibrary: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "bookmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Text("片段收藏")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text(0.5))
                Spacer(minLength: 4)
                if !clips.isEmpty {
                    Button { beginCompileClips() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: compilingClips ? "hourglass" : "wand.and.stars")
                            Text(compilingClips ? String(localized: "合成中…") : String(localized: "合成高光"))
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(compilingClips ? Theme.text(0.3) : theme.accent)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(theme.accent.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(compilingClips)
                    .help("把收藏片段按时间顺序合成一条新录音")
                }
                Text("\(clips.count)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.3))
            }

            if clips.isEmpty {
                Text("设好 A-B 后收藏，下次可直接试听")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
            } else {
                ForEach(clips) { clip in
                    clipRow(clip)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glass(radius: 18, unionID: "clipLibrary", namespace: glassNS)
        .padding(.horizontal, 6)
    }

    private func clipRow(_ clip: RecordingClip) -> some View {
        HStack(spacing: 8) {
            Button { previewClip(clip) } label: {
                Image(systemName: previewingClipID == clip.id && engine.isPlaying
                      ? "pause.fill" : "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(theme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .help("试听片段")

            VStack(alignment: .leading, spacing: 2) {
                Text(clip.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text(0.82))
                    .lineLimit(1)
                Text("\(formatDuration(clip.start)) – \(formatDuration(clip.end)) · \(formatDuration(clip.duration))")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.36))
            }
            .contentShape(Rectangle())
            .onTapGesture { previewClip(clip) }

            Spacer(minLength: 4)

            Button { loadClipRange(clip) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.text(0.4))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("把 A/B 设为这个片段")

            Button { deleteClip(clip) } label: {
                Image(systemName: "trash")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.text(0.32))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("删除片段")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Theme.surface(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
        .contextMenu {
            Button("重命名…") { beginRenameClip(clip) }
            Button("把 A/B 设为这个片段") { loadClipRange(clip) }
            Divider()
            Button("删除片段", role: .destructive) { deleteClip(clip) }
        }
    }

    private func beginCreateClip() {
        guard let range = abRange else { return }
        clipNameDraft = defaultClipName()
        clipPrompt = .create(start: range.start, end: range.end)
        cancelClipPreview()
    }

    private func beginRenameClip(_ clip: RecordingClip) {
        clipNameDraft = clip.name
        clipPrompt = .rename(id: clip.id)
    }

    private func commitClipPrompt() {
        guard let prompt = clipPrompt else { return }
        let name = clipNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        switch prompt {
        case .create(let start, let end):
            let final = name.isEmpty ? defaultClipName() : name
            store.addClip(RecordingClip(name: final, start: start, end: end), for: recording)
            showToast(String(localized: "已收藏片段"))
        case .rename(let id):
            guard !name.isEmpty else { clipPrompt = nil; return }
            store.renameClip(id: id, to: name, for: recording)
            showToast(String(localized: "已重命名片段"))
        case .compile:
            let fallback = String(format: String(localized: "%@ · 高光"), recording.title)
            let title = name.isEmpty ? fallback : name
            clipPrompt = nil
            compileClips(title: title)
            return
        }
        clipPrompt = nil
    }

    private func beginCompileClips() {
        guard !clips.isEmpty, !compilingClips else { return }
        clipNameDraft = String(format: String(localized: "%@ · 高光"), recording.title)
        clipPrompt = .compile(count: clips.count)
    }

    /// 按时间顺序裁剪每个收藏片段，再拼接成一条新录音，字幕时间轴同步平移。
    private func compileClips(title: String) {
        guard !compilingClips else { return }
        let ordered = clips.filter { $0.duration > 0.05 }.sorted { $0.start < $1.start }
        guard !ordered.isEmpty else {
            showToast(String(localized: "该录音没有可合成的收藏片段"))
            return
        }

        compilingClips = true
        busyText = String(localized: "正在合成高光录音…")
        errorText = nil
        let sources = ordered.map { ClipSource(recording: recording, clip: $0) }
        let fileBase = "\(recording.baseName)-高光"

        Task {
            defer {
                busyText = nil
                compilingClips = false
            }
            do {
                let output = try await ClipCompiler.compile(sources, fileBase: fileBase)
                guard let saved = store.saveCompilation(
                    url: output.url,
                    title: title,
                    duration: output.duration,
                    transcript: output.transcript,
                    segments: output.segments,
                    markers: output.markers
                ) else {
                    try? FileManager.default.removeItem(at: output.url)
                    errorText = String(localized: "高光合成失败")
                    showToast(String(localized: "高光合成失败"))
                    return
                }
                showToast(String(format: String(localized: "已生成高光录音「%@」"), saved.title))
            } catch {
                errorText = error.localizedDescription
                showToast(String(localized: "高光合成失败"))
            }
        }
    }

    private func defaultClipName() -> String {
        guard let range = abRange else { return String(localized: "片段") }
        if let seg = segments.first(where: { $0.time >= range.start - 1 && $0.time <= range.end }) {
            let cleaned = seg.text.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return String(cleaned.prefix(16)) }
        }
        return String(format: String(localized: "片段 %@–%@"),
                      formatDuration(range.start), formatDuration(range.end))
    }

    private func previewClip(_ clip: RecordingClip) {
        guard totalDuration > 0 else { return }
        if previewingClipID == clip.id, engine.isPlaying {
            engine.pause()
            cancelClipPreview()
            return
        }
        let start = min(max(0, clip.start), max(0, totalDuration - 0.1))
        let end = min(max(start + 0.1, clip.end), totalDuration)
        abA = start
        abB = end
        abLoop = false
        previewingClipID = clip.id
        clipPreviewEnd = end
        engine.seek(to: start)
        currentTime = start
        if !engine.isPlaying { engine.play(rate: rate, pitch: pitch) }
        Haptics.impact()
    }

    private func loadClipRange(_ clip: RecordingClip) {
        abA = clip.start
        abB = clip.end
        abLoop = false
        cancelClipPreview()
        engine.seek(to: clip.start)
        currentTime = clip.start
        showToast(String(format: String(localized: "已载入片段「%@」"), clip.name))
    }

    private func deleteClip(_ clip: RecordingClip) {
        if previewingClipID == clip.id {
            engine.pause()
            cancelClipPreview()
        }
        store.deleteClip(clip, for: recording)
        showToast(String(localized: "已删除片段"))
    }

    private func cancelClipPreview() {
        clipPreviewEnd = nil
        previewingClipID = nil
    }

    private func longFormPanel(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("AI 长文", systemImage: "sparkles.doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                Button { copyToPasteboard(text) } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.6))
                }
                .buttonStyle(.plain)
            }
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.85))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .glass(radius: 18, unionID: "longFormPanel", namespace: glassNS)
        .padding(.horizontal, 20)
    }

    private func generateLongForm(_ t: LongFormTemplate) {
        guard !transcript.isEmpty else { errorText = String(localized: "请先转写文字"); return }
        longFormBusy = true
        Task {
            defer { longFormBusy = false }
            do { longForm = try await aiEngine.generateLongForm(template: t, transcript: transcript) }
            catch { errorText = error.localizedDescription }
        }
    }

    private func generateCustom(_ ct: CustomTemplate) {
        guard !transcript.isEmpty else { errorText = String(localized: "请先转写文字"); return }
        longFormBusy = true
        Task {
            defer { longFormBusy = false }
            do {
                if LLMSettings.shared.isConfigured {
                    longForm = try await LLMClient.chat(system: ct.instruction, user: String(transcript.prefix(8000)))
                } else if #available(macOS 26.0, iOS 26.0, *) {
                    longForm = try await FoundationModelsBridge.generateLongForm(instruction: ct.instruction, text: transcript)
                } else {
                    longForm = "【\(ct.name)】\n\n" + transcript
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func exportMarkdownDoc() {
        let md = DocumentExporter.markdown(title: recording.title, createdAt: recording.createdAt,
                                           duration: totalDuration, transcript: transcript, summary: summary,
                                           template: templateStore.current)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(recording.baseName + ".md")
        try? DocumentExporter.exportMarkdown(md, to: url)
        shareFile(url)
    }

    private func exportPerSpeakerDoc() {
        let md = MeetingExport.markdown(title: recording.title,
                                        createdAt: recording.createdAt,
                                        duration: totalDuration,
                                        segments: segments)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(recording.baseName + "-逐人发言.md")
        try? DocumentExporter.exportMarkdown(md, to: url)
        shareFile(url)
    }

    private func exportPerSpeakerCSV() {
        let csv = MeetingExport.csv(segments: segments, totalDuration: totalDuration)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(recording.baseName + "-逐人发言.csv")
        try? csv.write(to: url, atomically: true, encoding: .utf8)
        shareFile(url)
    }

    private func exportPerSpeakerSummaryCSV() {
        let csv = MeetingExport.summaryCSV(segments: segments, duration: totalDuration)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(recording.baseName + "-发言汇总.csv")
        try? csv.write(to: url, atomically: true, encoding: .utf8)
        shareFile(url)
    }

    private func exportPDFDoc() {
        var lines = summary?.keyPoints.map { "· \($0)" } ?? []
        lines += transcript.components(separatedBy: "\n")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(recording.baseName + ".pdf")
        do { try DocumentExporter.exportPDF(title: recording.title, lines: lines, to: url); shareFile(url) }
        catch { errorText = error.localizedDescription }
    }

    private func shareFile(_ url: URL) {
        #if os(iOS)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.windows.first?
            .rootViewController?.present(vc, animated: true)
        #elseif os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    // MARK: - 朗读 / 日历 / 声纹 / 位置 / 格式
    private var extraToolsRow: some View {
        FlowRow(spacing: 8) {
            toolButton(reader.isSpeaking ? "停止" : "朗读",
                       icon: reader.isSpeaking ? "stop.fill" : "speaker.wave.2.fill") {
                if reader.isSpeaking { reader.stop() }
                else { reader.speak(transcript.isEmpty ? (summary?.headline ?? "") : transcript) }
            }
            toolButton("日历标题", icon: "calendar") { linkCalendar() }
            toolButton("声纹分人", icon: "person.2.fill") { diarize() }
            toolButton("去口头禅", icon: "scissors") { removeFillers() }
            toolButton("位置", icon: "mappin.and.ellipse") { tagLocation() }
            toolButton("地图", icon: "map") { showMap = true }
            Menu {
                Button("WAV") { exportAudioFormat("wav") }
                Button("MP3") { exportAudioFormat("mp3") }
                Button("M4A") { exportAudioFormat("m4a") }
                Divider()
                Button("Word 文档") { exportWordDoc() }
                Button("发送到 Notion") { sendNotion() }
                Button("发送到飞书") { sendFeishu() }
                Button("保存到飞书文档") { saveFeishuDoc() }
                Button("待办批量写入提醒事项") { exportAllActionItems() }
                Button("待办批量写入日历") { exportAllActionItemsToCalendar() }
                Button("导出 Notion 格式") { exportNotionFile() }
                Button("导出飞书格式") { exportFeishuFile() }
                Button("导出到 Obsidian") { exportObsidian() }
            } label: {
                Image(systemName: "square.and.arrow.up.on.square")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.icon())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface(0.055)))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "extraToolsRow", namespace: glassNS)
    }

    private func toolButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                Text(LocalizedStringKey(title)).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Theme.icon())
            // 不给 maxWidth: .infinity —— FlowRow 里会导致无法换行、被裁切
            .frame(minWidth: 58)
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface(0.055)))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var findMatches: [TranscriptSearch.Hit] {
        TranscriptSearch.search(query: findQuery,
                                segments: segments,
                                fallbackText: transcript,
                                mode: findMode,
                                caseSensitive: findCaseSensitive)
    }

    /// 跨段命中的提示（关键词被切在两段之间）
    private var crossSegmentHits: [(Int, Int, String)] {
        guard findMode == .plain else { return [] }
        return TranscriptSearch.crossSegmentMatches(query: findQuery, segments: segments)
    }

    /// 正则模式下的语法错误
    private var findRegexError: TranscriptSearch.SearchError? {
        guard findMode == .regex else { return nil }
        return TranscriptSearch.validateRegex(findQuery)
    }

    /// 输入框占位文案（随模式变化）
    private var findPlaceholder: String {
        switch findMode {
        case .plain: return String(localized: "在转写中查找，点击跳转…")
        case .regex: return String(localized: "正则表达式，如：方[AMES]言|识别")
        case .fuzzy: return String(localized: "模糊查找，允许 1~2 个字差异")
        }
    }

    private var findPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 搜索输入行
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.text(0.4))
                TextField(findPlaceholder, text: $findQuery)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.text())
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { jumpToNextHit() }
                if !findQuery.isEmpty {
                    // 命中计数 + 上下跳转
                    if !findMatches.isEmpty {
                        Text("\(currentHitIndex + 1)/\(findMatches.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.text(0.45))
                        Button { jumpToPrevHit() } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.text(0.55))
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "上一个"))
                        Button { jumpToNextHit() } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.text(0.55))
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "下一个"))
                    }
                    Button { findQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.35))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.surface(0.06), in: Capsule())

            // 模式切换行
            HStack(spacing: 6) {
                ForEach(TranscriptSearch.Mode.allCases) { m in
                    let on = findMode == m
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { findMode = m }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: m.icon)
                                .font(.system(size: 8, weight: .semibold))
                            Text(m.title)
                                .font(.system(size: 10, weight: on ? .semibold : .regular))
                        }
                        .foregroundStyle(on ? Color.white : Theme.text(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(on ? theme.accent : Theme.surface(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(m.title)
                    .accessibilityAddTraits(on ? [.isSelected, .isButton] : [.isButton])
                }

                // 大小写开关（精确/正则有效）
                if findMode != .fuzzy {
                    Button {
                        findCaseSensitive.toggle()
                    } label: {
                        Text("Aa")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(findCaseSensitive ? Color.white : Theme.text(0.55))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(findCaseSensitive ? theme.accent : Theme.surface(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "区分大小写"))
                }

                Spacer(minLength: 0)

                // 正则错误提示
                if let err = findRegexError {
                    Text(err.message)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.55))
                }
            }

            if !findQuery.isEmpty {
                if findMatches.isEmpty && crossSegmentHits.isEmpty {
                    Text(findMode == .fuzzy ? String(localized: "无近似匹配") : String(localized: "无匹配"))
                        .font(.system(size: 12)).foregroundStyle(Theme.text(0.3))
                }
                // 跨段命中提示
                ForEach(Array(crossSegmentHits.enumerated()), id: \.offset) { _, item in
                    Button {
                        if let seg = segments[safe: item.0] {
                            seek(toFraction: totalDuration > 0 ? seg.time / totalDuration : 0)
                            if !engine.isPlaying { togglePlay() }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                            Text(String(localized: "跨段匹配"))
                                .font(.system(size: 10, weight: .semibold))
                            Text(item.2)
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.accent.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                // 命中列表
                ForEach(Array(findMatches.prefix(30))) { hit in
                    Button {
                        jumpToHit(hit)
                    } label: {
                        HStack(spacing: 6) {
                            Text(formatDuration(hit.time))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.accent)
                            Text(hit.context)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text(0.8))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            // 模糊模式显示相似度
                            if findMode == .fuzzy && hit.score < 1 {
                                Text(String(format: "%.0f%%", hit.score * 100))
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(theme.accent.opacity(0.75))
                            }
                            if hit.ordinal - 1 == currentHitIndex {
                                Image(systemName: "location.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if findMatches.count > 30 {
                    Text(String(localized: "还有 \(findMatches.count - 30) 条…"))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.32))
                }
            }
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "findPanel", namespace: glassNS)
    }

    /// 当前高亮的命中序号
    private var currentHitIndex: Int {
        let hits = findMatches
        guard !hits.isEmpty else { return 0 }
        // 找最接近当前播放位置的命中
        var best = 0
        var bestDelta = Double.greatestFiniteMagnitude
        for (i, h) in hits.enumerated() {
            let delta = abs(h.time - currentTime)
            if delta < bestDelta { bestDelta = delta; best = i }
        }
        return best
    }

    private func jumpToHit(_ hit: TranscriptSearch.Hit) {
        seek(toFraction: totalDuration > 0 ? hit.time / totalDuration : 0)
        if !engine.isPlaying { togglePlay() }
    }

    private func jumpToNextHit() {
        let hits = findMatches
        guard !hits.isEmpty else { return }
        let next = (currentHitIndex + 1) % hits.count
        jumpToHit(hits[next])
    }

    private func jumpToPrevHit() {
        let hits = findMatches
        guard !hits.isEmpty else { return }
        let prev = (currentHitIndex - 1 + hits.count) % hits.count
        jumpToHit(hits[prev])
    }

    private func linkCalendar() {
        Task {
            if let t = await CalendarLink.suggestTitle(for: recording.createdAt) {
                store.rename(recording, to: t)
                showToast(String(localized: "已关联日历：\(t)"))
            } else {
                showToast(String(localized: "未找到匹配的日历事件"))
            }
        }
    }

    private func diarize() {
        let url = recording.url
        let segs = segments
        busyText = String(localized: "声纹分人中…")
        Task.detached(priority: .userInitiated) {
            let out = SpeakerDiarizer.assign(url: url, segments: segs)
            await MainActor.run {
                self.busyText = nil
                self.segments = out
                self.store.setTranscript(self.transcript, segments: out, for: self.recording)
                self.showToast(String(localized: "已按声纹聚类分人"))
            }
        }
    }

    private func tagLocation() {
        LocationTagger.shared.request()
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let loc = LocationTagger.shared.lastLocation {
                store.setLocation(recording, lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
                showToast(String(localized: "已打位置标签"))
            } else {
                showToast(String(localized: "未获取到位置（请授权）"))
            }
        }
    }

    private func exportAudioFormat(_ ext: String) {
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(recording.baseName + ".\(ext)")
        Task {
            do {
                switch ext {
                case "wav": try FormatExporter.exportWAV(src: recording.url, dst: dst)
                case "mp3": try FormatExporter.exportMP3(src: recording.url, dst: dst)
                default: try await FormatExporter.exportM4A(src: recording.url, dst: dst)
                }
                shareFile(dst)
            } catch { errorText = error.localizedDescription }
        }
    }

    private func removeFillers() {
        busyText = String(localized: "去口头禅中…")
        let url = recording.url
        let segs = segments
        Task {
            defer { busyText = nil }
            do {
                let r = try await FillerRemover.remove(url: url, segments: segs)
                store.replaceFile(of: recording, withTempURL: r.url)
                showToast(String(format: String(localized: "已去除 %.1fs 口头禅"), r.removed))
                dismiss()
            } catch { errorText = error.localizedDescription }
        }
    }

    private func currentMarkdown() -> String {
        DocumentExporter.markdown(title: recording.title, createdAt: recording.createdAt,
                                  duration: totalDuration, transcript: transcript, summary: summary,
                                  template: templateStore.current)
    }

    private func sendNotion() {
        let md = currentMarkdown()
        Task {
            do {
                try await Integrations.shared.sendNotion(title: recording.title,
                                                          markdown: md,
                                                          summary: summary,
                                                          segments: segments,
                                                          duration: totalDuration,
                                                          createdAt: recording.createdAt)
                showToast(String(localized: "已发送到 Notion"))
            } catch { errorText = error.localizedDescription }
        }
    }

    private func sendFeishu() {
        let text = summaryText.isEmpty ? transcript : summaryText
        Task {
            do {
                try await Integrations.shared.sendFeishu(title: recording.title,
                                                          text: text,
                                                          summary: summary,
                                                          segments: segments,
                                                          duration: totalDuration)
                showToast(String(localized: "已发送到飞书"))
            } catch { errorText = error.localizedDescription }
        }
    }

    /// 用飞书开放平台把当前录音写成一篇云文档（docx）
    private func saveFeishuDoc() {
        guard FeishuAPI.shared.isConfigured else {
            errorText = String(localized: "请先在设置 › 同步与集成 › 飞书应用 里填写 App ID 和 App Secret")
            return
        }
        Task {
            do {
                let url = try await FeishuAPI.shared.createMeetingDoc(
                    title: recording.title,
                    createdAt: recording.createdAt,
                    duration: totalDuration,
                    segments: segments,
                    summary: summary,
                    markers: recording.markers
                )
                if let url {
                    #if os(iOS)
                    UIPasteboard.general.string = url.absoluteString
                    #endif
                    showToast(String(localized: "已保存到飞书文档，链接已复制"))
                } else {
                    showToast(String(localized: "已保存到飞书文档"))
                }
            } catch { errorText = error.localizedDescription }
        }
    }

    /// 把纪要里的全部待办一次写入系统「提醒事项」
    private func exportAllActionItems() {
        let items = summary?.actionItems ?? []
        guard !items.isEmpty else {
            showToast(String(localized: "没有待办可导出"))
            return
        }
        busyText = String(localized: "正在写入提醒事项…")
        Task {
            defer { busyText = nil }
            do {
                let n = try await ReminderIntegration.addAllToReminders(
                    items.map { ($0.text, ReminderIntegration.suggestDueDate(for: $0.text)) })
                showToast(String(localized: "已写入 \(n) 条提醒"))
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// 把纪要里的全部待办一次写入系统「日历」
    private func exportAllActionItemsToCalendar() {
        let items = summary?.actionItems ?? []
        guard !items.isEmpty else {
            showToast(String(localized: "没有待办可导出"))
            return
        }
        busyText = String(localized: "正在写入日历…")
        Task {
            defer { busyText = nil }
            do {
                let n = try await ReminderIntegration.addAllToCalendar(
                    items.map { ($0.text, ReminderIntegration.suggestDueDate(for: $0.text)) })
                showToast(String(localized: "已写入 \(n) 个日程"))
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// 导出 Notion 格式文件（复制到 Notion / 粘贴到任意 Markdown 编辑器）
    private func exportNotionFile() {
        let md = DocumentExporter.notion(title: recording.title, createdAt: recording.createdAt,
                                         duration: totalDuration, transcript: transcript,
                                         summary: summary, segments: segments)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(recording.baseName + "-notion.md")
        try? md.write(to: url, atomically: true, encoding: .utf8)
        shareFile(url)
        showToast(String(localized: "已导出 Notion 格式"))
    }

    /// 导出飞书格式文件
    private func exportFeishuFile() {
        let md = DocumentExporter.feishu(title: recording.title, createdAt: recording.createdAt,
                                         duration: totalDuration, transcript: transcript,
                                         summary: summary, segments: segments)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(recording.baseName + "-feishu.md")
        try? md.write(to: url, atomically: true, encoding: .utf8)
        shareFile(url)
        showToast(String(localized: "已导出飞书格式"))
    }

    private func exportObsidian() {
        let md = currentMarkdown()
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "选择 Obsidian 仓库"
        if panel.runModal() == .OK, let dir = panel.url {
            do { try Integrations.shared.exportObsidian(title: recording.title, markdown: md, to: dir); showToast(String(localized: "已导出到 Obsidian")) }
            catch { errorText = error.localizedDescription }
        }
        #else
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(recording.baseName + ".md")
        try? md.write(to: dst, atomically: true, encoding: .utf8)
        shareFile(dst)
        #endif
    }

    private func exportWordDoc() {
        var lines = summary?.keyPoints.map { "· \($0)" } ?? []
        lines += transcript.components(separatedBy: "\n")
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(recording.baseName + ".rtf")
        do { try DocumentExporter.exportWord(title: recording.title, lines: lines, to: dst); shareFile(dst) }
        catch { errorText = error.localizedDescription }
    }

    // MARK: - AI 增强（纠错/情绪/声纹/RSS/样式）
    private var aiExtraRow: some View {
        FlowRow(spacing: 8) {
            toolButton("智能", icon: "sparkles") { smartProcess() }
            toolButton("纠错", icon: "text.badge.checkmark") { proofread() }
            toolButton("情绪", icon: "face.smiling") { analyzeSentiment() }
            toolButton("注册声纹", icon: "person.crop.circle.badge.plus") { showVoiceprintAlert = true }
            toolButton("声纹命名", icon: "person.text.rectangle") { nameByVoiceprint() }
            toolButton("AI标签", icon: "tag") { aiAutoTags() }
            Menu {
                Button("生成播客 RSS") { generateRSS() }
                Divider()
                ForEach(VideoExporter.Style.allCases) { s in
                    Button {
                        videoStyle = s
                        VideoExporter.Style.current = s
                    } label: {
                        if videoStyle == s { Label(s.title, systemImage: "checkmark") } else { Text("视频样式·\(s.title)") }
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.icon())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.surface(0.055)))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "aiExtraRow", namespace: glassNS)
    }

    private func sentimentRow(_ s: AIExtras.Sentiment) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "face.smiling")
                .foregroundStyle(s.score > 0.6 ? Color.green : (s.score < 0.4 ? Color.orange : Color.cyan))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("情绪·\(s.label)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.icon())
                    Text("\(Int(s.score * 100))% 积极").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text(0.5))
                }
                if !s.note.isEmpty {
                    Text(s.note).font(.system(size: 12)).foregroundStyle(Theme.text(0.5)).lineLimit(2)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "sentimentRow", namespace: glassNS)
    }

    private func proofread() {
        busyText = String(localized: "AI 纠错中…")
        Task {
            defer { busyText = nil }
            let corrected = await TranscriptProofreader.correct(transcript)
            transcript = corrected
            store.setTranscript(corrected, segments: segments, for: recording)
            showToast(String(localized: "已完成转写纠错"))
        }
    }

    private func analyzeSentiment() {
        Task { sentiment = await AIExtras.analyzeSentiment(transcript) }
    }

    private var notesPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("备注", systemImage: "note.text")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                Button {
                    store.setNotes(recording, notes: notes)
                    showToast(String(localized: "备注已保存"))
                } label: {
                    Label("保存", systemImage: "checkmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.accent.opacity(0.9))
                }
                .buttonStyle(.plain)
            }
            TextEditor(text: $notes)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text())
                .scrollContentBackground(.hidden)
                .frame(minHeight: 64)
                .padding(8)
                .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(.horizontal, 24)
        .glass(radius: 18, unionID: "notesPanel", namespace: glassNS)
    }

    private func smartProcess() {
        busyText = String(localized: "智能处理中…")
        Task {
            defer { busyText = nil }
            let r = await SmartPipeline.process(recording, store: store)
            transcript = r.transcript
            segments = store.recordings.first(where: { $0.id == recording.id })?.segments ?? []
            mood = store.recordings.first(where: { $0.id == recording.id })?.mood
            summary = r.summary.isEmpty ? nil : r.summary
            showToast(String(localized: "智能处理完成"))
        }
    }

    private func aiAutoTags() {
        guard !transcript.isEmpty else { errorText = String(localized: "请先转写文字"); return }
        Task {
            var tags: [String] = []
            if LLMSettings.shared.isConfigured {
                if let r = try? await LLMClient.chat(
                    system: "为这段录音转写提取3-5个简短标签（每行一个，不超过6字，不要序号）。",
                    user: String(transcript.prefix(3000))) {
                    tags = r.components(separatedBy: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && $0.count <= 8 }
                }
            }
            if tags.isEmpty {
                tags = Array(SummaryEngine.summarize(text: transcript, duration: 0).keywords.prefix(4))
            }
            for t in tags.prefix(5) { store.addTag(t, for: recording) }
            showToast(tags.isEmpty ? String(localized: "未能提取标签") : String(localized: "已加 \(min(5, tags.count)) 个标签"))
        }
    }

    private func nameByVoiceprint() {
        let named = VoiceprintStore.shared.nameSegments(url: recording.url, segments: segments)
        segments = named
        store.setTranscript(transcript, segments: named, for: recording)
        showToast(String(localized: "已按声纹命名说话人"))
        detectSelfIntro()
    }

    private func aiChapterTitles() {
        Task {
            chapterTitles = await AIExtras.chapterTitles(chapters: chapters, segments: segments, transcript: transcript)
            showToast(String(localized: "已生成章节标题"))
        }
    }

    private func generateRSS() {
        let rss = PodcastRSS.generate(store: store, channelTitle: "AI录音播客",
                                      baseURL: LLMSettings.shared.customBaseURL.isEmpty ? "https://example.com/audio/" : LLMSettings.shared.customBaseURL,
                                      author: "AI录音")
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("podcast.xml")
        try? rss.write(to: dst, atomically: true, encoding: .utf8)
        shareFile(dst)
    }

    private func addActionToReminders(_ item: MeetingSummary.ActionItem) {
        Task {
            do {
                let due = ReminderIntegration.suggestDueDate(for: item.text)
                try await ReminderIntegration.addToReminders(title: item.text, due: due)
                showToast(String(localized: "已添加到提醒事项"))
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func addActionToCalendar(_ item: MeetingSummary.ActionItem) {
        Task {
            do {
                let start = ReminderIntegration.suggestDueDate(for: item.text)
                try await ReminderIntegration.addToCalendar(title: item.text, start: start)
                showToast(String(localized: "已添加到日历"))
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func autoAssignSpeakers() {
        guard !segments.isEmpty else {
            showToast(String(localized: "还没有转写分段"))
            return
        }
        // 真实声学分离：k-means 特征聚类 + 轮廓系数自动估计人数（替换旧的 i%2 占位）
        var updated = SpeakerDiarizer.assign(url: recording.url, segments: segments)
        // 已注册声纹时直接按声纹命名（「张三/李四」替代「说话人1/2」）
        updated = VoiceprintStore.shared.nameSegments(url: recording.url, segments: updated)
        segments = updated
        store.setTranscript(transcript, segments: updated, for: recording)
        let named = updated.compactMap(\.speaker).count
        showToast(named > 0
                  ? String(localized: "已区分 \(Set(updated.compactMap(\.speaker)).count) 位说话人（\(named) 段），可逐个点击调整")
                  : String(localized: "无法分离说话人（音频过短或特征不足），可手动点击分段指定"))
    }

    private func cycleSpeaker(_ seg: TranscriptSegment) {
        guard let i = segments.firstIndex(where: { $0.id == seg.id }) else { return }
        let speakers = ["说话人1", "说话人2", "说话人3"]
        let next: String?
        if let current = segments[i].speaker {
            if let idx = speakers.firstIndex(of: current), idx + 1 < speakers.count {
                next = speakers[idx + 1]
            } else {
                next = nil
            }
        } else {
            next = speakers[0]
        }
        segments[i].speaker = next
        store.setTranscript(transcript, segments: segments, for: recording)
    }

    // MARK: - 说话人重命名（全局生效：改一个名字，同一录音里所有同说话人的段落一起改）

    /// 本录音中出现过的说话人（按首次出现顺序）
    private var speakerList: [String] {
        var seen: [String] = []
        for s in segments {
            if let name = s.speaker, !name.isEmpty, !seen.contains(name) {
                seen.append(name)
            }
        }
        return seen
    }

    /// 重命名：oldName → newName，本录音内所有同说话人段落一起改
    /// 自我介绍自动命名：说话人还是「说话人 N」这类默认名时，给出命名建议
    private func detectSelfIntro() {
        // 开发预览 / App Store 截图里不弹系统对话框
        guard !DemoData.isDemo else { return }
        let suggestions = SelfIntroDetector.detect(in: segments)
        guard let s = suggestions.first(where: { sug in
            guard let sp = sug.speaker, !sp.isEmpty else { return false }
            // 只对默认名提示，已经是真人名的就不打扰
            return sp.hasPrefix("说话人") || sp.lowercased().hasPrefix("speaker")
        }) else { return }
        withAnimation(.easeOut(duration: 0.2)) { selfIntroSuggestion = s }
    }

    private func renameSpeaker(from oldName: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != oldName else { return }
        var updated = segments
        for i in updated.indices {
            if updated[i].speaker == oldName { updated[i].speaker = trimmed }
        }
        segments = updated
        // 转写全文里也替换「[旧名]」前缀，保持与分段一致
        let newTranscript = transcript.replacingOccurrences(of: "[\(oldName)]", with: "[\(trimmed)]")
        transcript = newTranscript
        store.setTranscript(newTranscript, segments: segments, for: recording)
        showToast(String(localized: "已重命名为「\(trimmed)」"))
    }

    /// 说话人时长统计（秒）——委托 MeetingStats，与时间轴/逐人导出同一口径
    private func speakerDurations() -> [(name: String, seconds: Double)] {
        MeetingStats.speakerStats(segments: segments, totalDuration: totalDuration)
            .map { (name: $0.id, seconds: $0.seconds) }
            .sorted { $0.seconds > $1.seconds }
    }

    /// 说话人配色：稳定哈希（与对话时间轴同色；不再随列表位置变色）
    private func speakerColor(_ name: String) -> Color {
        MarkerPalette.color(at: MeetingStats.speakerColor(name, palette: MarkerPalette.names))
    }

    /// 说话人概览条：头像 + 名字 + 说话时长占比，点按改名
    private var speakerOverview: some View {
        let durations = speakerDurations()
        let total = durations.reduce(0) { $0 + $1.seconds }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("说话人")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("长按标签或点这里改名")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.35))
            }
            .foregroundStyle(Theme.text(0.5))

            ForEach(durations, id: \.name) { item in
                let ratio = total > 0 ? item.seconds / total : 0
                Button {
                    renameTarget = item.name
                    renameText = item.name
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(speakerColor(item.name))
                            .frame(width: 8, height: 8)
                        Text(item.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.text(0.85))
                            .lineLimit(1)
                        Text(formatDuration(item.seconds))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.text(0.4))
                        // 占比条
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.surface(0.08))
                                Capsule()
                                    .fill(Theme.text(0.3))
                                    .frame(width: max(3, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 4)
                        Text("\(Int((ratio * 100).rounded()))%")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.text(0.45))
                            .frame(width: 30, alignment: .trailing)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Theme.surface(0.04), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(String(localized: "重命名「\(item.name)」"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.surface(0.03), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// 纪要模板选择条：不依赖是否已生成纪要，随时可切换
    private var summaryTemplateBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text(0.4))
            Text(String(localized: "纪要模板"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text(0.45))
            Spacer(minLength: 6)

            // 当前模板按钮
            Menu {
                Section {
                    ForEach(templateStore.allTemplates) { t in
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { templateStore.currentID = t.id }
                            Haptics.impact()
                        } label: {
                            Label(t.name, systemImage: templateStore.currentID == t.id ? "checkmark" : t.icon)
                        }
                    }
                }
                Section {
                    Button { showTemplateEditor = true } label: {
                        Label(String(localized: "新建 / 编辑模板"), systemImage: "slider.horizontal.3")
                    }
                    Button { showTemplateImporter = true } label: {
                        Label(String(localized: "导入模板"), systemImage: "square.and.arrow.down")
                    }
                    Button { showTemplateShare = true } label: {
                        Label(String(localized: "分享 / 二维码"), systemImage: "qrcode")
                    }
                    Button { exportCurrentTemplate() } label: {
                        Label(String(localized: "导出当前模板"), systemImage: "doc.badge.arrow.up")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: templateStore.current.icon)
                        .font(.system(size: 10, weight: .semibold))
                    Text(templateStore.current.name)
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(theme.accent, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "选择纪要模板"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glass(radius: 16, unionID: "summaryTemplateBar", namespace: glassNS)
        .padding(.horizontal, 20)
    }

    /// 导出当前模板为 JSON 文件
    private func exportCurrentTemplate() {
        do {
            let url = try templateStore.writeExportFile([templateStore.current])
            shareFile(url)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private var summaryPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("智能纪要", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                Button { copyToPasteboard(summaryText) } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.6))
                }
                .buttonStyle(.plain)
            }

            if let s = summary {
                if !s.headline.isEmpty {
                    Text(s.headline)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text(0.9))
                        .lineLimit(2)
                }
                if !s.keyPoints.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pointsSectionTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text(0.4))
                        ForEach(Array(s.keyPoints.enumerated()), id: \.offset) { _, p in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•").foregroundStyle(theme.accent.opacity(0.8))
                                Text(p).font(.system(size: 11)).foregroundStyle(Theme.text(0.8))
                            }
                        }
                    }
                }
                if !s.decisions.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(decisionsSectionTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text(0.4))
                        ForEach(Array(s.decisions.enumerated()), id: \.offset) { _, d in
                            HStack(alignment: .top, spacing: 6) {
                                Text("✓").foregroundStyle(theme.accent.opacity(0.85))
                                Text(d).font(.system(size: 11)).foregroundStyle(Theme.text(0.75))
                            }
                        }
                    }
                }
                if !s.keywords.isEmpty {
                    FlowRow(spacing: 6) {
                        ForEach(s.keywords, id: \.self) { kw in
                            Text(kw)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.accent.opacity(0.9))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Theme.shadeBright.opacity(0.12), in: Capsule())
                        }
                    }
                }
                if !s.actionItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(actionsSectionTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text(0.4))
                        ForEach(s.actionItems) { item in
                            HStack(alignment: .top, spacing: 6) {
                                Text(formatDuration(item.time))
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.shadeDeep)
                                    .frame(width: 34, alignment: .leading)
                                    .padding(.top, 2)
                                Text(item.text)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.text(0.85))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button { addActionToReminders(item) } label: {
                                    Image(systemName: "checklist")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.text(0.7))
                                        .padding(.horizontal, 5).padding(.vertical, 3)
                                        .background(Theme.surface(0.08), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("添加到提醒事项")
                                Button { addActionToCalendar(item) } label: {
                                    Image(systemName: "calendar.badge.plus")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.text(0.7))
                                        .padding(.horizontal, 5).padding(.vertical, 3)
                                        .background(Theme.surface(0.08), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("添加到日历")
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .glass(radius: 18, unionID: "summaryPanel", namespace: glassNS)
        .padding(.horizontal, 20)
    }

    private var summaryText: String {
        guard let s = summary else { return "" }
        var lines: [String] = []
        if !s.headline.isEmpty { lines.append("概要：\(s.headline)") }
        if !s.keyPoints.isEmpty {
            lines.append("要点：\n" + s.keyPoints.map { "· \($0)" }.joined(separator: "\n"))
        }
        if !s.decisions.isEmpty {
            lines.append("结论：\n" + s.decisions.map { "· \($0)" }.joined(separator: "\n"))
        }
        if !s.actionItems.isEmpty {
            lines.append("待办：\n" + s.actionItems.map { "· \($0.text)" }.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n\n")
    }

    // MARK: - 自动命名 / 章节 / 音质
    private func autoTitle() {
        store.applyAutoTitle(recording)
        showToast(String(localized: "已自动命名"))
    }

    private func detectChapters() {
        let url = recording.url
        Task.detached(priority: .userInitiated) {
            let chs = AudioEditor.detectChapters(url: url)
            await MainActor.run {
                self.chapters = chs
                self.showToast(chs.count > 1 ? String(localized: "检测到 \(chs.count) 个章节") : String(localized: "未检测到明显章节"))
            }
        }
    }

    private func enhanceAudio() {
        busyText = String(localized: "正在智能增强…")
        errorText = nil
        Task {
            defer { busyText = nil }
            do {
                let out = try await AudioEditor.enhanceAudio(url: recording.url)
                store.replaceFile(of: recording, withTempURL: out)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func analyzeQuality() {
        let url = recording.url
        Task.detached(priority: .utility) {
            let q = AudioEditor.analyzeQuality(url: url)
            await MainActor.run { self.quality = q }
        }
    }

    private var chapterBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("章节（\(chapters.count)）", systemImage: "list.number")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                Spacer()
                Button { aiChapterTitles() } label: {
                    Label("AI标题", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.accent.opacity(0.9))
                }
                .buttonStyle(.plain)
                Button { chapters = [] } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.35))
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(chapters.enumerated()), id: \.offset) { i, t in
                        Button {
                            seek(toFraction: totalDuration > 0 ? t / totalDuration : 0)
                        } label: {
                            VStack(spacing: 1) {
                                Text(i < chapterTitles.count ? chapterTitles[i] : "章节 \(i + 1)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                Text(formatDuration(t))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.text(0.6))
                            }
                            .foregroundStyle(Theme.text())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.surface(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func qualityRow(_ q: AudioQuality) -> some View {
        HStack(spacing: 10) {
            Image(systemName: q.clipping ? "exclamationmark.triangle.fill" : "waveform.badge.magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(q.clipping ? Color.orange : (q.score >= 70 ? Color.green : Color.yellow))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("音质评分")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.45))
                    Text("\(q.score) 分")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text())
                    Text(String(format: "SNR %.0f dB", q.snrDB))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.text(0.5))
                }
                Text(q.hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.6))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .glass(radius: 18, unionID: "qualityRow", namespace: glassNS)
    }

    /// 生成分享卡片图片：复制到剪贴板并存入「下载」文件夹
    private func shareCard() {
        let card = ShareCardView(
            title: recording.title,
            duration: totalDuration > 0 ? totalDuration : recording.duration,
            date: recording.createdAt,
            waveform: analyzer.bars,
            mood: mood,
            stats: SpeechStats.compute(segments: segments, totalDuration: totalDuration)
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0

        #if os(macOS)
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            showToast(String(localized: "生成卡片失败"))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        let dest = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads")
            .appendingPathComponent("\(recording.baseName)-分享.png")
        try? png.write(to: dest)
        showToast(String(localized: "卡片已复制并保存到「下载」文件夹"))
        #else
        if let image = renderer.uiImage {
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            showToast(String(localized: "已保存到相册"))
        }
        #endif
    }

    // MARK: - 组件
    private func pill(icon: String, text: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(highlighted ? theme.accent : Theme.surface(0.65))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(highlighted ? theme.accent.opacity(0.16) : Theme.surface(0.07)))
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func actionButton(icon: String, title: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(highlighted ? theme.accent : Theme.surface(0.8))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface(0.055)))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.surface(0.06)))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(highlighted ? theme.accent.opacity(0.5) : Theme.hairline, lineWidth: 1))
            
        }
        .buttonStyle(.plain)
    }

    private func circleButton(icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(Theme.icon())
                .frame(width: size, height: size)
                .background(Theme.card, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon == "gobackward.15" ? "后退15秒" : (icon == "goforward.15" ? "前进15秒" : icon))
        .accessibilityAddTraits(.isButton)
    }

    private func formattedRate(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))x" : String(format: "%.2gx", value)
    }

    private func copyToPasteboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    // MARK: - 播放
    private func setupPlayer() {
        try? engine.load(url: recording.url)
        totalDuration = engine.totalDuration
        engine.onFinished = { [engine, loop, rate, pitch] in
            if loop {
                engine.seek(to: 0)
                engine.play(rate: rate, pitch: pitch)
            }
        }
    }

    private func togglePlay() {
        guard totalDuration > 0 else { return }
        cancelClipPreview()
        if engine.isPlaying {
            engine.pause()
        } else {
            if currentTime >= totalDuration - 0.05 {
                engine.seek(to: 0)
            }
            engine.play(rate: rate, pitch: pitch)
        }
    }

    private func skip(_ seconds: Double) {
        guard totalDuration > 0 else { return }
        cancelClipPreview()
        let target = min(max(0, currentTime + seconds), max(0, totalDuration - 0.05))
        engine.seek(to: target)
    }

    private func seek(toFraction fraction: Double) {
        guard totalDuration > 0 else { return }
        cancelClipPreview()
        let target = min(max(0, fraction), 1) * totalDuration
        engine.seek(to: target)
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeIn(duration: 0.3)) {
                if toast == text { toast = nil }
            }
        }
    }

    // MARK: - 转写
    private func startTranscribe() {
        errorText = nil
        let nonApple = ASRRouter.useNonApple
        busyText = nonApple ? ASRRouter.busyLabel : String(localized: "正在本地识别…")
        Task {
            defer { busyText = nil }
            do {
                if nonApple {
                    if ASRRouter.isProbablyOffline {
                        errorText = String(localized: "当前无网络，转写需要联网。你可以切到 Apple 本地引擎（离线可用）。")
                        return
                    }
                    let text = try await ASRRouter.transcribe(url: recording.url)
                    transcript = text
                    segments = text.isEmpty ? [] : [TranscriptSegment(time: 0, text: text)]
                    store.setTranscript(text, segments: segments, for: recording)
                    detectSelfIntro()
                } else {
                    let output = try await transcriber.transcribe(url: recording.url, language: transcribeLanguage)
                    transcript = output.text
                    segments = output.segments
                    store.setTranscript(output.text, segments: output.segments, for: recording)
                    detectSelfIntro()
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// 一键删掉所有长静音
    private func jumpCut() {
        busyText = String(localized: "正在删除长静音…")
        errorText = nil
        Task {
            defer { busyText = nil }
            do {
                let result = try await AudioEditor.removeLongSilences(url: recording.url)
                store.replaceFile(of: recording, withTempURL: result.url)
                showToast(String(format: String(localized: "已删除 %.1f 秒静音"), result.removed))
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    // MARK: - 编辑
    private func normalizeAudio() {
        busyText = String(localized: "正在标准化音量并降噪…")
        errorText = nil
        Task {
            defer { busyText = nil }
            do {
                let out = try await AudioEditor.normalizeAndDenoise(url: recording.url)
                store.replaceFile(of: recording, withTempURL: out)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - 可换行标签布局

struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 波形（含标记与选区）

struct WaveformProgressView: View {
    let bars: [Float]
    let progress: Double
    var duration: Double = 0
    var markers: [RecordingMarker] = []
    var selection: ClosedRange<Double>?
    /// A-B 复读选区（归一化 0...1）
    var abRange: ClosedRange<Double>?
    /// 章节起始时间（秒）：波形上沿画倒三角节点，与标记竖线区分
    var chapters: [Double] = []
    var onSeek: ((Double) -> Void)?
    /// 点击标记点时回调
    var onMarkerTap: ((RecordingMarker) -> Void)?

    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var groupStore = MarkerGroupStore.shared

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard !bars.isEmpty else { return }
                let count = bars.count
                let slot = size.width / CGFloat(count)
                let barWidth = max(2.0, slot * 0.55)
                let midY = size.height / 2
                let maxH = size.height - 6

                for (i, value) in bars.enumerated() {
                    let x = CGFloat(i) * slot + (slot - barWidth) / 2
                    let h = max(3.0, CGFloat(min(1, max(0, value))) * maxH)
                    let rect = CGRect(x: x, y: midY - h / 2, width: barWidth, height: h)
                    let played = progress > 0 && Double(i) / Double(max(1, count - 1)) <= progress

                    let color: Color = played
                        ? waveColor(t: Double(min(1, value)))
                        : Theme.surface(0.14)

                    context.fill(
                        RoundedRectangle(cornerRadius: barWidth / 2).path(in: rect),
                        with: .color(color)
                    )
                }

                // 选区
                if let selection {
                    let x0 = CGFloat(selection.lowerBound) * size.width
                    let x1 = CGFloat(selection.upperBound) * size.width
                    let rect = CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: size.height)
                    context.fill(Path(rect), with: .color(theme.accent.opacity(0.12)))
                    context.stroke(Path(rect), with: .color(theme.accent.opacity(0.55)), lineWidth: 1)
                }

                // A-B 复读选区：底色 + 边界 + 角标，和裁剪选区区分开
                if let abRange {
                    let x0 = CGFloat(abRange.lowerBound) * size.width
                    let x1 = CGFloat(abRange.upperBound) * size.width
                    let rect = CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: size.height)
                    context.fill(Path(rect), with: .color(theme.accent.opacity(0.13)))
                    for x in [x0, x1] {
                        let line = CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)
                        context.fill(Path(line), with: .color(theme.accent.opacity(0.85)))
                    }
                    if x1 - x0 > 30 {
                        for (x, label) in [(x0 + 8, "A"), (x1 - 8, "B")] {
                            let badge = CGRect(x: x - 7, y: 2, width: 14, height: 14)
                            context.fill(Path(roundedRect: badge, cornerRadius: 4),
                                         with: .color(theme.accent.opacity(0.92)))
                            context.draw(
                                Text(label)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white),
                                at: CGPoint(x: x, y: 9),
                                anchor: .center
                            )
                        }
                    }
                }

                // 章节节点：波形上沿倒三角（与标记竖线视觉区分）
                if duration > 0 {
                    for t in chapters where t > 0.5 {
                        let x = CGFloat(min(1, max(0, t / duration))) * size.width
                        let w: CGFloat = 8
                        let h: CGFloat = 6
                        let tri = Path { pth in
                            pth.move(to: CGPoint(x: x - w / 2, y: 0))
                            pth.addLine(to: CGPoint(x: x + w / 2, y: 0))
                            pth.addLine(to: CGPoint(x: x, y: h))
                            pth.closeSubpath()
                        }
                        context.fill(tri, with: .color(Theme.surface(0.55)))
                    }
                }

                // 标记：按分组着色，未分组用主题色
                if duration > 0 {
                    for m in markers {
                        let x = CGFloat(min(1, max(0, m.time / duration))) * size.width
                        let rect = CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)
                        context.fill(Path(rect), with: .color(markerColor(m).opacity(0.85)))
                    }
                }

                // 播放头
                if progress > 0 && progress < 1 {
                    let x = CGFloat(progress) * size.width
                    let line = CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)
                    context.fill(Path(line), with: .color(Theme.surface(0.6)))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let width = max(1, geo.size.width)
                        let fraction = Double(value.location.x / width)
                        onSeek?(min(1, max(0, fraction)))
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard duration > 0, !markers.isEmpty else { return }
                        let width = max(1, geo.size.width)
                        for m in markers {
                            let mx = CGFloat(min(1, max(0, m.time / duration))) * width
                            if abs(mx - value.location.x) < 12 {
                                onMarkerTap?(m)
                                return
                            }
                        }
                    }
            )
        }
    }

    /// 标记颜色：分组色优先，其次自定义色，最后主题色
    private func markerColor(_ marker: RecordingMarker) -> Color {
        if marker.colorIndex >= 0 { return MarkerPalette.color(at: marker.colorIndex) }
        let gi = groupStore.colorIndex(of: marker.group)
        if gi >= 0 { return MarkerPalette.color(at: gi) }
        return theme.accent
    }
}
