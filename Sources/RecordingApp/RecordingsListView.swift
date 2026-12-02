import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// 列表排序方式
private enum SortOrder: String, CaseIterable, Identifiable {
    case date, duration, size, manual
    var id: String { rawValue }
    var title: String {
        switch self {
        case .date: return String(localized: "按时间")
        case .duration: return String(localized: "按时长")
        case .size: return String(localized: "按大小")
        case .manual: return String(localized: "手动排序")
        }
    }
}

/// 手动排序的拖放代理：只接受同一「置顶 / 普通」分组内的行
private struct ManualReorderDropDelegate: DropDelegate {
    let targetID: UUID
    let targetPinned: Bool
    let draggingID: UUID?
    let draggingPinned: Bool?
    let onTarget: (UUID?) -> Void
    let onDrop: (UUID) -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        guard let draggingID, draggingID != targetID,
              let draggingPinned, draggingPinned == targetPinned else { return false }
        return info.hasItemsConforming(to: [.fileURL, .text])
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        onTarget(targetID)
    }

    func dropExited(info: DropInfo) {
        onTarget(nil)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard validateDrop(info: info), let draggingID else { return false }
        let handled = onDrop(draggingID)
        onTarget(nil)
        return handled
    }
}

/// 录音列表
struct RecordingsListView: View {
    @EnvironmentObject var store: RecordingStore
    @ObservedObject private var theme = Theme.shared
    @StateObject private var transcriber = SpeechTranscriber()

    @State private var selected: RecordingStore.Recording?
    @State private var pendingDelete: RecordingStore.Recording?
    /// Mac 三栏：当前预览的录音（点行只切预览，不弹窗）
    @State private var macPreviewID: UUID?
    /// 全局搜索命中后要打开的播放页
    @State private var macOpenPlayerID: UUID?
    @State private var macOpenPlayerTime: Double = 0
    @State private var renaming: RecordingStore.Recording?
    @State private var renameText = ""
    @State private var query = ""
    @State private var showingTrash = false
    @State private var importing = false
    /// 跨录音高光片段库
    @State private var showClipLibrary = false

    // 多选与批量
    @State private var selectMode = false
    @State private var selection = Set<UUID>()
    @State private var batchBusy: String?

    // 拖拽
    @State private var isDropTarget = false
    @State private var toast: String?
    /// 观察元数据/保存错误：任一编辑类操作落盘失败都弹一次提示（不再无声无息）
    /// 错误提示去重（同一消息只弹一次）
    @State private var saveErrorReporter = SaveErrorReporter()
    @State private var sortOrder: SortOrder =
        SortOrder(rawValue: UserDefaults.standard.string(forKey: "list.sortOrder") ?? "") ?? .date
    /// 正在拖动的行与当前悬停的目标行（手动排序）
    @State private var draggingID: UUID?
    @State private var dropTargetID: UUID?
    @State private var filterTag: String? = nil
    @State private var filterSpeaker: String? = nil
    /// 当前浏览的组织视图：nil = 全部；.folder(nil) = 未归档；.folder(id) = 某文件夹；.smart(id) = 智能收藏夹
    @State private var browseTarget: BrowseTarget? = nil
    @State private var showNewFolderSheet = false
    @State private var showSmartFolderSheet = false
    @State private var showTagManager = false
    @State private var showBatchMoveSheet = false
    /// 待移动的录音（单条右键移动时为单元素集合；批量时为 selection）
    @State private var moveTargetIDs: Set<UUID> = []
    /// 组织项重命名（文件夹 / 智能收藏夹）
    @State private var renamingOrg: BrowseTarget? = nil
    @State private var orgNameDraft = ""
    /// 正在编辑规则的智能收藏夹
    @State private var editingSmart: SmartFolder? = nil

    /// 组织视图目标
    enum BrowseTarget: Equatable {
        case folder(UUID?)
        case smart(UUID)
    }
    @State private var subtitleFormatTarget: RecordingStore.Recording? = nil
    @State private var semanticMode = false
    @State private var semanticScores: [UUID: Double] = [:]
    @State private var semanticBusy = false
    // 全局全文搜索（跨录音）
    @State private var globalSearchMode = false
    @State private var globalMode: TranscriptSearch.Mode = .plain
    @State private var globalCaseSensitive = false
    @State private var globalGroups: [GlobalSearch.Group] = []
    @State private var globalBusy = false
    @State private var globalJumpTarget: GlobalSearch.Result?
    /// 全局搜索的来源筛选（只看某条录音）
    @State private var globalSourceFilter: UUID?
    /// 全局搜索排序方式
    @State private var globalSortMode: GlobalSearch.SortMode = .time
    /// 是否显示跨录音声纹聚类面板
    @State private var showSpeakerCluster = false
    /// 是否显示 HTML 导出主题面板
    @State private var showHTMLTheme = false
    /// 是否显示跨录音说话人改名面板
    @State private var showGlobalRename = false
    /// HTML 导出主题
    @State private var htmlTheme = SearchResultExporter.HTMLTheme.fromThemeName(Theme.shared.accentName)
    @State private var tagTarget: RecordingStore.Recording?
    @State private var showMap = false
    @State private var showKnowledge = false
    /// 从飞书妙记导入
    @State private var importingMinute = false
    @StateObject private var pipeline = BatchPipeline()

    var body: some View {
        listSync
            // 元数据/保存错误统一提示：任一编辑操作落盘失败都可见
            .onReceive(store.$saveErrorMessage) { msg in
                guard let msg, saveErrorReporter.shouldReport(msg) else { return }
                self.showToast(msg)
            }
            .onAppear {
                // 开发预览：--demo-batch 直接进入多选并选中前三条
                if CommandLine.arguments.contains("--demo-batch") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        selectMode = true
                        selection = Set(sortedItems.prefix(3).map(\.id))
                    }
                }
                if CommandLine.arguments.contains("--demo-theme") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        showHTMLTheme = true
                    }
                }
                if CommandLine.arguments.contains("--demo-rename")
                    || CommandLine.arguments.contains("--demo-names")
                    || CommandLine.arguments.contains("--demo-merge") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        showGlobalRename = true
                    }
                }
                if CommandLine.arguments.contains("--demo-cluster") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        showSpeakerCluster = true
                    }
                }
                if CommandLine.arguments.contains("--demo-clip-library") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        showClipLibrary = true
                    }
                }
            }
            .sheet(isPresented: $showHTMLTheme) {
                HTMLThemeSheet(theme: $htmlTheme)
            }
            .sheet(isPresented: $showGlobalRename) {
                GlobalSpeakerRenameSheet()
                    .environmentObject(store)
            }
            .onReceive(NotificationCenter.default.publisher(for: .globalSpeakerRenamed)) { note in
                if let info = note.object as? (String, String, Int) {
                    showToast(String(localized: "已把 \(info.2) 条录音里的「\(info.0)」改为「\(info.1)」"))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .speakerClusterApplied)) { note in
                let n = note.object as? Int ?? 0
                showToast(String(localized: "已统一 \(n) 条录音的说话人命名"))
            }
    }

    /// 列表交互层：状态联动、批量进度、说话人/高光面板弹层。
    /// 拆成独立子视图以降低单条修饰符链的类型检查复杂度。
    @ViewBuilder
    private var listSync: some View {
        listShell
            .onChange(of: pipeline.progress) { _, p in
                batchBusy = p.isEmpty ? nil : p
            }
            .onChange(of: sortOrder) { _, order in
                UserDefaults.standard.set(order.rawValue, forKey: "list.sortOrder")
                updateWindowDragPolicy()
            }
            .onAppear { updateWindowDragPolicy() }
            .onDisappear {
                #if os(macOS)
                // 离开列表页时恢复窗口背景拖动
                for w in NSApp.windows where w.title == "AI录音" {
                    w.isMovableByWindowBackground = true
                }
                #endif
            }
            .onChange(of: query) { _, _ in
                recomputeSemantic()
                recomputeGlobal()
            }
            .onChange(of: semanticMode) { _, _ in recomputeSemantic() }
            .onChange(of: globalSearchMode) { _, _ in recomputeGlobal() }
            .onChange(of: globalMode) { _, _ in recomputeGlobal() }
            .onChange(of: globalCaseSensitive) { _, _ in recomputeGlobal() }
            .onChange(of: globalSortMode) { _, _ in recomputeGlobal() }
            .onReceive(NotificationCenter.default.publisher(for: .demoGlobalSearch)) { note in
                guard let q = note.object as? String else { return }
                globalSearchMode = true
                query = q
                if CommandLine.arguments.contains("--demo-semantic") {
                    globalSortMode = .semantic
                }
                recomputeGlobal()
            }
            .onChange(of: store.cloud.statusText) { _, newVal in
                if !newVal.isEmpty { showToast(newVal) }
            }
            .sheet(isPresented: $showSpeakerCluster) {
                SpeakerClusterSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showClipLibrary) {
                GlobalClipLibrarySheet { saved in
                    showToast(String(format: String(localized: "已生成高光录音「%@」"), saved.title))
                    #if os(macOS)
                    withAnimation(.easeOut(duration: 0.2)) { macPreviewID = saved.id }
                    #else
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { selected = saved }
                    #endif
                }
                .environmentObject(store)
                #if os(iOS)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                #endif
            }
            .onReceive(NotificationCenter.default.publisher(for: .macPreviewRecording)) { note in
                guard let id = note.object as? UUID else { return }
                if let rec = store.recordings.first(where: { $0.id == id }) {
                    withAnimation(.easeOut(duration: 0.15)) { macPreviewID = rec.id }
                }
            }
    }

    /// 列表外壳：基础布局 + 导入/删除/重命名/标签等弹层修饰。
    @ViewBuilder
    private var listShell: some View {
        ZStack {
            AppCanvasBackground()

            VStack(spacing: 0) {
                header
                if !showingTrash && !store.recordings.isEmpty { tagFilterBar }
                #if !os(macOS)
                // macOS 的批量条在列表列内（macBatchBar），不再用顶部整条
                if selectMode && !showingTrash { batchBar }
                #endif
                content
            }

            if isDropTarget {
                dropOverlay
            }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .padding(.bottom, 20)
                        .transition(.opacity)
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget) { providers in
            handleDrop(providers)
            return true
        }
        .modifier(MacPlayerRouteModifier(store: store,
                                         targetID: $macOpenPlayerID,
                                         seekTime: $macOpenPlayerTime))
        .sheet(item: $selected) { rec in
            PlayerView(recording: rec).environmentObject(store)
                #if os(iOS)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                #endif
        }
        .sheet(item: $globalJumpTarget) { result in
            // 全局搜索跳转：打开对应录音并定位到命中时间
            if let rec = store.recordings.first(where: { $0.id == result.recordingID }) {
                PlayerView(recording: rec, initialSeekTime: result.time)
                    .environmentObject(store)
                    #if os(iOS)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    #endif
            }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.audio, .movie, .video, .mpeg4Movie, .quickTimeMovie],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    let before = Set(store.recordings.map(\.id))
                    let n = await store.importMedia(urls: urls)
                    store.autoTranscribeAfterImport(store.recordings.filter { !before.contains($0.id) })
                    showToast(n > 0 ? String(localized: "已导入 \(n) 个音视频") : String(localized: "没有可导入的音视频"))
                }
            case .failure(let error):
                showToast(error.localizedDescription)
            }
        }
        .alert("删除这条录音？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("移到回收站", role: .destructive) {
                if let rec = pendingDelete, !store.delete(rec) {
                    // 删除失败（磁盘满/权限）时给出原因，而不是无声无息
                    showToast(store.saveErrorMessage ?? String(localized: "删除失败"))
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("\(pendingDelete?.title ?? "") 会先放进回收站，可以再恢复。")
        }
        .alert("重命名", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("名称", text: $renameText)
            Button("保存") {
                if let rec = renaming { store.rename(rec, to: renameText) }
                renaming = nil
            }
            Button("取消", role: .cancel) { renaming = nil }
        }
        .sheet(item: $tagTarget) { rec in
            TagEditorView(recording: rec).environmentObject(store)
        }
        .sheet(isPresented: $showMap) {
            RecordingsMapView().environmentObject(store)
        }
        .sheet(isPresented: $showKnowledge) {
            KnowledgeQAView().environmentObject(store)
        }
        .sheet(isPresented: $importingMinute) {
            MinuteImportSheet { title in
                showToast(String(localized: "已导入妙记：\(title)"))
            }
            .environmentObject(store)
        }
        .sheet(item: $subtitleFormatTarget) { rec in
            SubtitleFormatSheet(recording: rec) { fmt in
                exportSubtitle(rec, format: fmt)
            }
        }
    }

    // MARK: - 头部
    private var header: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(showingTrash ? "回收站" : "录音列表")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.text())
                    Text(subtitleText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.42))
                }
                Spacer()

                if showingTrash {
                    iconButton("chevron.left", help: "返回录音列表") {
                        withAnimation(.easeOut(duration: 0.2)) {
                            showingTrash = false
                            selectMode = false
                            selection.removeAll()
                        }
                    }
                } else {
                    if !store.recordings.isEmpty {
                        iconButton(selectMode ? "checkmark.circle.fill" : "checklist",
                                   help: selectMode ? "退出多选" : "多选",
                                   highlighted: selectMode) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                selectMode.toggle()
                                selection.removeAll()
                            }
                        }
                    }
                    if store.recordings.contains(where: { !$0.clips.isEmpty }) {
                        iconButton("wand.and.stars", help: "高光片段库") { showClipLibrary = true }
                    }
                    iconButton("arrow.down.doc", help: "导入外部音频") { importing = true }
                }
                moreMenu
            }

            if !showingTrash && !store.recordings.isEmpty && !selectMode {
                searchField
                if !store.allSpeakers.isEmpty {
                    speakerFilterBar
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private var subtitleText: String {
        if showingTrash {
            if store.trash.isEmpty { return String(localized: "回收站是空的") }
            let days = RecordingStore.trashRetentionDays
            return String(localized: "\(store.trash.count) 条 · 可恢复或清空 · 超过 \(days) 天自动清理")
        }
        if store.recordings.isEmpty { return String(localized: "暂无录音 · 可直接把音频文件拖进来") }
        let size = ByteCountFormatter.string(
            fromByteCount: store.recordings.reduce(Int64(0)) { $0 + $1.byteSize },
            countStyle: .file
        )
        let totalDur = store.recordings.reduce(0) { $0 + $1.duration }
        return String(localized: "共 \(store.recordings.count) 条 · \(formatDuration(totalDur)) · \(size) · 仅存本机")
    }

    /// 搜索范围：本机列表 / 跨录音全文 / 语义
    private enum SearchScope: String, CaseIterable, Identifiable {
        case local, full, semantic
        var id: String { rawValue }
        var title: String {
            switch self {
            case .local: return String(localized: "本机")
            case .full: return String(localized: "全文")
            case .semantic: return String(localized: "语义")
            }
        }
        var icon: String {
            switch self {
            case .local: return "text.magnifyingglass"
            case .full: return "doc.text.magnifyingglass"
            case .semantic: return "sparkles"
            }
        }
    }

    private var searchScope: SearchScope {
        if globalSearchMode { return .full }
        if semanticMode { return .semantic }
        return .local
    }

    private func setSearchScope(_ scope: SearchScope) {
        switch scope {
        case .local:
            globalSearchMode = false
            semanticMode = false
        case .full:
            semanticMode = false
            globalSearchMode = true
        case .semantic:
            globalSearchMode = false
            semanticMode = true
        }
    }

    private var searchPlaceholder: String {
        switch searchScope {
        case .local: return String(localized: "搜索标题、转写、标签、笔记")
        case .full: return String(localized: "全文搜索所有录音…")
        case .semantic: return String(localized: "用一句话找录音…")
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.text(0.4))
            TextField(searchPlaceholder, text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text())
                .autocorrectionDisabled()
            if globalSearchMode {
                if globalBusy {
                    ProgressView().controlSize(.mini)
                }
            } else if semanticBusy {
                ProgressView().controlSize(.mini)
            }
            // 搜索范围写在明面上，不再用两个含义不明的图标切换
            Menu {
                ForEach(SearchScope.allCases) { scope in
                    Button {
                        setSearchScope(scope)
                    } label: {
                        if searchScope == scope {
                            Label(scope.title, systemImage: "checkmark")
                        } else {
                            Label(scope.title, systemImage: scope.icon)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(searchScope.title)
                        .font(.system(size: 10, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .semibold))
                }
                .foregroundStyle(searchScope == .local ? Theme.text(0.45) : theme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    searchScope == .local ? Theme.surface(0.05) : theme.accent.opacity(0.12),
                    in: Capsule()
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "搜索范围"))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .glassCapsule()
    }

    /// 说话人筛选条（横向 chip，点按切换筛选）
    private var speakerFilterBar: some View {
        let speakers = store.allSpeakers
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(speakers.prefix(12), id: \.self) { name in
                    let on = filterSpeaker == name
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            filterSpeaker = on ? nil : name
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(on ? theme.accent : speakerTint(name).opacity(0.75))
                                .frame(width: 5, height: 5)
                            Text(name)
                                .font(.system(size: 11, weight: on ? .semibold : .regular))
                        }
                        .foregroundStyle(on ? theme.accent : Theme.text(0.68))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(on ? theme.accent.opacity(0.13) : Theme.surface(0.05))
                        )
                        .overlay(
                            Capsule().strokeBorder(on ? theme.accent.opacity(0.32) : Theme.hairline,
                                                   lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(name)")
                    .accessibilityAddTraits(on ? [.isSelected, .isButton] : [.isButton])
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 2)
        }
    }

    /// 说话人配色：按在全局列表中的序号取主题色阶
    private func speakerTint(_ name: String) -> Color {
        let idx = store.allSpeakers.firstIndex(of: name) ?? 0
        return MarkerPalette.color(at: idx % MarkerPalette.names.count)
    }

    private func iconButton(_ icon: String, help: String,
                            highlighted: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(highlighted ? theme.accent : Theme.icon())
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var locationLabel: String {
        store.isInICloudDrive ? "iCloud Drive" : "本机"
    }

    private var moreMenu: some View {
        Menu {
            if showingTrash {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showingTrash = false
                        selectMode = false
                        selection.removeAll()
                    }
                } label: {
                    Label("返回录音列表", systemImage: "chevron.left")
                }
                Button(role: .destructive) {
                    store.emptyTrash()
                    showToast(String(localized: "已清空回收站"))
                } label: {
                    Label("清空回收站", systemImage: "trash.slash")
                }
                .disabled(store.trash.isEmpty)
            } else {
                if !store.recordings.isEmpty {
                    Menu {
                        ForEach(SortOrder.allCases) { order in
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { sortOrder = order }
                            } label: {
                                if sortOrder == order {
                                    Label(order.title, systemImage: "checkmark")
                                } else {
                                    Text(order.title)
                                }
                            }
                        }
                    } label: {
                        Label("排序：\(sortOrder.title)", systemImage: "arrow.up.arrow.down")
                    }
                }

                Menu {
                    Button {} label: {
                        Label("存储位置：\(locationLabel)", systemImage: "folder")
                    }
                    .disabled(true)
                    if store.isInICloudDrive {
                        Button {
                            relocateToDefault()
                        } label: {
                            Label("迁回本机默认位置", systemImage: "internaldrive")
                        }
                    } else {
                        Button {
                            relocateToICloudDrive()
                        } label: {
                            Label("迁移到 iCloud Drive（免费同步）", systemImage: "icloud")
                        }
                    }
                    Button {
                        chooseCustomFolder()
                    } label: {
                        Label("选择其他文件夹…", systemImage: "folder.badge.gearshape")
                    }
                } label: {
                    Label("存储位置 · \(locationLabel)", systemImage: "folder")
                }

                Divider()

                Button {
                    autoTagTopics()
                } label: {
                    Label("自动分主题", systemImage: "square.grid.2x2")
                }
                Button {
                    showMap = true
                } label: {
                    Label("地图回顾", systemImage: "map")
                }
                Button {
                    showKnowledge = true
                } label: {
                    Label("问所有录音", systemImage: "books.vertical.fill")
                }
                Button {
                    importingMinute = true
                } label: {
                    Label("从飞书妙记导入", systemImage: "waveform.badge.plus")
                }
                Button {
                    showSpeakerCluster = true
                } label: {
                    Label("跨录音声纹聚类", systemImage: "person.3.sequence.fill")
                }
                Button {
                    showGlobalRename = true
                } label: {
                    Label("跨录音说话人改名", systemImage: "person.text.rectangle")
                }

                #if os(macOS)
                Divider()
                Button {
                    NSWorkspace.shared.open(store.storageFolder)
                } label: {
                    Label("在访达中打开录音文件夹", systemImage: "finder")
                }
                #endif

                Divider()

                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showingTrash = true
                        selectMode = false
                        selection.removeAll()
                    }
                } label: {
                    Label("回收站", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.icon())
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多")
    }

    private func relocateToICloudDrive() {
        guard let url = RecordingStore.iCloudDriveRoot() else {
            showToast(String(localized: "未检测到 iCloud Drive，请先登录 iCloud 并开启 iCloud 云盘"))
            return
        }
        showToast(store.relocate(to: url) ? String(localized: "已迁移到 iCloud Drive，录音将自动同步") : String(localized: "迁移失败"))
    }

    private func relocateToDefault() {
        showToast(store.relocate(to: RecordingStore.defaultRoot()) ? String(localized: "已迁回本机默认位置") : String(localized: "迁移失败"))
    }

    private func chooseCustomFolder() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "选择录音库位置"
        if panel.runModal() == .OK, let url = panel.url {
            showToast(store.relocate(to: url) ? String(localized: "已迁移录音库") : String(localized: "迁移失败"))
        }
        #endif
    }

    private var tagFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                // 组织视图：全部 / 未归档 / 文件夹 / 智能收藏夹 / 管理
                orgChip("全部", icon: "tray.full", target: nil)
                orgChip("未归档", icon: "tray", target: .folder(nil))
                ForEach(store.folders, id: \.id) { f in
                    orgChip(f.name, icon: f.icon, target: .folder(f.id))
                        .draggable(f.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let str = items.first,
                                  let fromIdx = store.folders.firstIndex(where: { $0.id.uuidString == str }),
                                  let toIdx = store.folders.firstIndex(where: { $0.id == f.id }),
                                  fromIdx != toIdx else { return false }
                            store.moveFolder(from: fromIdx, to: toIdx)
                            return true
                        }
                }
                ForEach(store.smartFolders, id: \.id) { sf in
                    orgChip(sf.name, icon: sf.icon, target: .smart(sf.id), smart: true)
                }
                // 新建与管理
                Button {
                    showNewFolderSheet = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text(0.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.surface(0.05)))
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    showSmartFolderSheet = true
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text(0.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.surface(0.05)))
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    showTagManager = true
                } label: {
                    Image(systemName: "tag")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text(0.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.surface(0.05)))
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Divider().frame(height: 14)

                filterChip("全部标签", tag: nil)
                ForEach(store.allTags, id: \.self) { tag in
                    filterChip(tag, tag: tag)
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 8)
        .sheet(isPresented: $showNewFolderSheet) {
            NewFolderSheet { name, icon in
                _ = store.createFolder(name: name, icon: icon)
            }
            .presentationDetents([.height(220)])
        }
        .sheet(isPresented: $showSmartFolderSheet, onDismiss: { editingSmart = nil }) {
            SmartFolderBuilderSheet(existing: editingSmart) { name, icon, rule in
                if let e = editingSmart {
                    store.updateSmartFolder(e.id, name: name, icon: icon, rule: rule)
                } else {
                    _ = store.createSmartFolder(name: name, icon: icon, rule: rule)
                }
            }
        }
        .alert("重命名", isPresented: Binding(
            get: { renamingOrg != nil },
            set: { if !$0 { renamingOrg = nil } })) {
            TextField("名称", text: $orgNameDraft)
            Button("保存") {
                let name = orgNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if let target = renamingOrg, !name.isEmpty {
                    switch target {
                    case .folder(let id):
                        if let id { store.renameFolder(id, to: name) }
                    case .smart(let id):
                        store.updateSmartFolder(id, name: name)
                    }
                }
                renamingOrg = nil
            }
            Button("取消", role: .cancel) { renamingOrg = nil }
        }
        .sheet(isPresented: $showTagManager) {
            TagManagerSheet(store: store)
        }
        .sheet(isPresented: $showBatchMoveSheet) {
            BatchMoveSheet(targetIDs: moveTargetIDs.isEmpty ? selection : moveTargetIDs) {
                moveTargetIDs = []
                selection.removeAll()
            }
        }
    }

    private func orgChip(_ title: String, icon: String,
                         target: BrowseTarget?, smart: Bool = false) -> some View {
        let selected = browseTarget == target
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { browseTarget = target }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: smart ? "sparkles" : icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? theme.accent : Theme.text(0.6))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(selected ? theme.accent.opacity(0.14) : Theme.surface(0.05)))
            .overlay(Capsule().strokeBorder(selected ? theme.accent.opacity(0.3) : Theme.hairline,
                                            lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contextMenu { orgMenu(target) }
    }

    /// 文件夹 / 智能收藏夹的管理菜单
    @ViewBuilder
    private func orgMenu(_ target: BrowseTarget?) -> some View {
        switch target {
        case .folder(let id):
            if let id, let f = store.folders.first(where: { $0.id == id }) {
                Button("重命名…") {
                    renamingOrg = .folder(id)
                    orgNameDraft = f.name
                }
                Button("删除文件夹", role: .destructive) { store.deleteFolder(id) }
            } else {
                Text("未归档视图（不可管理）")
            }
        case .smart(let id):
            if let sf = store.smartFolders.first(where: { $0.id == id }) {
                Button("重命名…") {
                    renamingOrg = .smart(id)
                    orgNameDraft = sf.name
                }
                Button("编辑规则…") {
                    editingSmart = sf
                    showSmartFolderSheet = true
                }
                Button("删除收藏夹", role: .destructive) { store.deleteSmartFolder(id) }
            }
        case nil:
            EmptyView()
        }
    }

    private func filterChip(_ title: String, tag: String?) -> some View {
        let selected = filterTag == tag
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { filterTag = tag }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? theme.accent : Theme.text(0.6))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? theme.accent.opacity(0.14) : Theme.surface(0.05)))
                .overlay(Capsule().strokeBorder(selected ? theme.accent.opacity(0.3) : Theme.hairline,
                                                lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func recomputeSemantic() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard semanticMode, !q.isEmpty, SemanticSearch.isAvailable else {
            semanticScores = [:]
            semanticBusy = false
            return
        }
        let candidates = store.recordings.filter {
            !($0.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        guard !candidates.isEmpty else {
            semanticScores = [:]
            semanticBusy = false
            return
        }
        let ids = candidates.map(\.id)
        let texts = candidates.map { $0.transcript ?? "" }
        semanticBusy = true
        Task.detached(priority: .userInitiated) {
            let ranked = SemanticSearch.rank(query: q, candidates: texts)
            var dict: [UUID: Double] = [:]
            for (index, score) in ranked where index < ids.count {
                dict[ids[index]] = score
            }
            let scores = dict
            await MainActor.run {
                self.semanticScores = scores
                self.semanticBusy = false
            }
        }
    }

    // MARK: - 批量条
    private var batchBar: some View {
        HStack(spacing: 8) {
            Button {
                if selection.count == store.recordings.count {
                    selection.removeAll()
                } else {
                    selection = Set(store.recordings.map(\.id))
                }
            } label: {
                Text(selection.count == store.recordings.count ? "取消全选" : "全选")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text(0.75))
            }
            .buttonStyle(.plain)

            Spacer()

            if let batchBusy {
                Text(batchBusy)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.55))
            }

            batchButton("转写", icon: "text.quote", disabled: selection.isEmpty) {
                batchTranscribe()
            }
            batchButton("命名", icon: "wand.and.stars", disabled: selection.isEmpty) {
                batchAutoName()
            }
            batchButton("移动", icon: "folder", disabled: selection.isEmpty) {
                moveTargetIDs = selection
                showBatchMoveSheet = true
            }
            batchButton("合并", icon: "arrow.triangle.merge", disabled: selection.count < 2) {
                batchMerge()
            }
            batchButton("导出", icon: "square.and.arrow.up", disabled: selection.isEmpty) {
                batchExport()
            }
            batchButton("表格", icon: "tablecells", disabled: selection.isEmpty) {
                batchExportCSV()
            }
            batchButton("智能", icon: "sparkles", disabled: selection.isEmpty) {
                runPipeline()
            }
            batchButton("删除", icon: "trash", disabled: selection.isEmpty, danger: true) {
                batchDelete()
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private func batchButton(_ title: String, icon: String,
                             disabled: Bool, danger: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(danger ? Color.red.opacity(0.9) : Theme.surface(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.surface(0.055)))
            .overlay(Capsule().fill(Theme.surface(0.06)))
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    // MARK: - 内容
    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        if !showingTrash, !store.recordings.isEmpty,
           !(globalSearchMode && !query.trimmingCharacters(in: .whitespaces).isEmpty) {
            macTwoPaneContent
        } else {
            singlePaneContent
        }
        #else
        singlePaneContent
        #endif
    }

    private var singlePaneContent: some View {
        if showingTrash {
            return AnyView(trashContent)
        } else if store.recordings.isEmpty {
            return AnyView(emptyState)
        } else if globalSearchMode && !query.trimmingCharacters(in: .whitespaces).isEmpty {
            return AnyView(globalSearchContent)
        } else {
            return AnyView(listContent)
        }
    }

    #if os(macOS)
    /// Mac 批量条：与列表同宽，操作以图标 + 文字紧凑排布
    private var macBatchBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(String(format: String(localized: "%lld 项已选"), selection.count))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.5))
                Spacer(minLength: 4)
                Button {
                    if selection.count == sortedItems.count {
                        selection.removeAll()
                    } else {
                        selection = Set(sortedItems.map(\.id))
                    }
                } label: {
                    Text(selection.count == sortedItems.count ? "取消全选" : "全选")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text(0.55))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        selectMode = false
                        selection.removeAll()
                    }
                } label: {
                    Text("退出")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text(0.45))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 5) {
                macBatchChip("转写", icon: "text.quote", disabled: selection.isEmpty) {
                    batchTranscribe()
                }
                macBatchChip("移动", icon: "folder", disabled: selection.isEmpty) {
                    moveTargetIDs = selection
                    showBatchMoveSheet = true
                }
                macBatchChip("导出", icon: "square.and.arrow.up", disabled: selection.isEmpty) {
                    batchExport()
                }
                macBatchChip("合并", icon: "arrow.triangle.merge", disabled: selection.count < 2) {
                    batchMerge()
                }
                macBatchChip("表格", icon: "tablecells", disabled: selection.isEmpty) {
                    batchExportCSV()
                }
                Spacer(minLength: 0)
                macBatchChip("删除", icon: "trash", disabled: selection.isEmpty, danger: true) {
                    batchDelete()
                }
            }

            if let batchBusy {
                Text(batchBusy)
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.text(0.45))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface(0.02))
    }

    private func macBatchChip(_ title: String, icon: String,
                              disabled: Bool, danger: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold))
                Text(LocalizedStringKey(title)).font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(danger ? Color.red.opacity(0.85) : Theme.text(0.65))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.surface(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
    }

    /// Mac：左列表 + 右预览
    private var macTwoPaneContent: some View {
        macTwoPane
            .background(macBatchShortcuts())
            .onKeyPress(.upArrow) {
                moveMacPreview(-1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveMacPreview(1)
                return .handled
            }
            .onKeyPress(.return) {
                if let rec = macPreviewRecording { selected = rec }
                return .handled
            }
    }

    private var macTwoPane: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if selectMode {
                    macBatchBar
                    Rectangle()
                        .fill(Theme.cardBorder)
                        .frame(height: 1)
                }
                listContent
            }
            .frame(width: 380)
            .clipped()

            Rectangle()
                .fill(Theme.cardBorder)
                .frame(width: 1)

            if let rec = macPreviewRecording {
                MacRecordingPreview(
                    recording: rec,
                    waveform: store.thumbnails[rec.id],
                    onOpen: { selected = rec },
                    onOpenInNewWindow: {
                        PlayerWindowManager.shared.open(recording: rec, store: store)
                    },
                    onExportAudio: { exportAudio(rec) },
                    onRevealInFinder: {
                        NSWorkspace.shared.activateFileViewerSelecting([rec.url])
                    },
                    onDelete: { pendingDelete = rec }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.text(0.3))
                    Text("选择一条录音查看波形与转写")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.35))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.pageBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// ⇧ 连选：从上次锚点到当前行整段选中
    private func extendMacSelection(to rec: RecordingStore.Recording) {
        let items = sortedItems
        guard let anchorID = macPreviewID,
              let from = items.firstIndex(where: { $0.id == anchorID }),
              let to = items.firstIndex(where: { $0.id == rec.id }) else {
            selection.insert(rec.id)
            return
        }
        let range = from <= to ? from...to : to...from
        for item in items[range] { selection.insert(item.id) }
    }

    /// ⌘A 全选 / Delete 删除 / ⌘E 导出（仅 Mac 多选模式）
    private func macBatchShortcuts() -> some View {
        Group {
            Button("") {
                selectMode = true
                selection = Set(sortedItems.map(\.id))
            }
            .keyboardShortcut("a", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)

            Button("") {
                guard !selection.isEmpty else { return }
                batchDelete()
            }
            .keyboardShortcut(.delete, modifiers: [])
            .opacity(0)
            .frame(width: 0, height: 0)

            Button("") {
                guard !selection.isEmpty else { return }
                batchExport()
            }
            .keyboardShortcut("e", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
        }
    }

    /// ↑ / ↓ 在预览栏里切换录音
    private func moveMacPreview(_ delta: Int) {
        let items = sortedItems
        guard !items.isEmpty else { return }
        let currentIndex = items.firstIndex(where: { $0.id == macPreviewRecording?.id }) ?? 0
        let next = min(max(0, currentIndex + delta), items.count - 1)
        withAnimation(.easeOut(duration: 0.12)) {
            macPreviewID = items[next].id
        }
    }

    /// 预览用录音：优先用户选中，否则第一条
    private var macPreviewRecording: RecordingStore.Recording? {
        if let id = macPreviewID, let rec = store.recordings.first(where: { $0.id == id }) {
            return rec
        }
        return store.recordings.first
    }
    #endif

    /// 全局搜索结果（按录音分组）
    private var globalSearchContent: some View {
        VStack(spacing: 0) {
            // 模式切换 + 统计
            HStack(spacing: 6) {
                ForEach(TranscriptSearch.Mode.allCases) { m in
                    let on = globalMode == m
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { globalMode = m }
                        recomputeGlobal()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: m.icon).font(.system(size: 8, weight: .semibold))
                            Text(m.title).font(.system(size: 10, weight: on ? .semibold : .regular))
                        }
                        .foregroundStyle(on ? theme.accent : Theme.text(0.55))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(on ? theme.accent.opacity(0.13) : Theme.surface(0.05), in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? theme.accent.opacity(0.3) : Theme.hairline,
                                                        lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                if globalMode != .fuzzy {
                    Button {
                        globalCaseSensitive.toggle()
                        recomputeGlobal()
                    } label: {
                        Text("Aa")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(globalCaseSensitive ? theme.accent : Theme.text(0.55))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(globalCaseSensitive ? theme.accent.opacity(0.13) : Theme.surface(0.05), in: Capsule())
                            .overlay(Capsule().strokeBorder(globalCaseSensitive ? theme.accent.opacity(0.3) : Theme.hairline,
                                                            lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "区分大小写"))
                }

                Spacer(minLength: 0)

                // 语义排序
                Button {
                    globalSortMode = globalSortMode == .time ? .semantic : .time
                    recomputeGlobal()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: globalSortMode.icon)
                            .font(.system(size: 9, weight: .semibold))
                        Text(globalSortMode.title)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(globalSortMode == .semantic ? theme.accent : Theme.text(0.55))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(globalSortMode == .semantic ? theme.accent.opacity(0.13) : Theme.surface(0.05), in: Capsule())
                    .overlay(Capsule().strokeBorder(globalSortMode == .semantic ? theme.accent.opacity(0.3) : Theme.hairline,
                                                    lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(globalSortMode == .semantic
                      ? String(localized: "按语义相关度排序（说法不同但意思相同排前面）")
                      : String(localized: "按时间排序"))

                Spacer(minLength: 4)

                // 导出
                Menu {
                    ForEach(SearchResultExporter.Format.allCases) { f in
                        Button {
                            exportGlobalResults(f)
                        } label: {
                            Label(f.title, systemImage: f.icon)
                        }
                    }
                    Divider()
                    Button {
                        showHTMLTheme = true
                    } label: {
                        Label(String(localized: "导出主题…"), systemImage: "paintpalette")
                    }
                    Divider()
                    Button {
                        sendGlobalToNotion()
                    } label: {
                        Label(String(localized: "发送到 Notion"), systemImage: "square.and.arrow.up.right")
                    }
                    Button {
                        sendGlobalToFeishu()
                    } label: {
                        Label(String(localized: "发送到飞书"), systemImage: "paperplane")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.surface(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(globalGroups.isEmpty)
                .help(String(localized: "导出搜索结果"))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            if globalGroups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(Theme.text(0.25))
                    Text(globalBusy ? String(localized: "搜索中…") : String(localized: "所有录音里都没找到"))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text(0.4))
                    if globalMode == .regex, let err = TranscriptSearch.validateRegex(query) {
                        Text(err.message)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.45))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        // 统计图
                        SearchStatsView(groups: globalGroups, query: query) { recordingID in
                            // 点击来源排行 → 只看该录音的命中
                            globalSourceFilter = (globalSourceFilter == recordingID) ? nil : recordingID
                        }

                        // 按来源筛选提示
                        if let rid = globalSourceFilter,
                           let g = globalGroups.first(where: { $0.recordingID == rid }) {
                            HStack(spacing: 6) {
                                Text(String(localized: "只看「\(g.recordingTitle)」"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.accent)
                                Button {
                                    globalSourceFilter = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.text(0.4))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.accent.opacity(0.12), in: Capsule())
                        }

                        ForEach(filteredGlobalGroups) { group in
                            globalGroupView(group)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    /// 单条录音的命中分组
    private func globalGroupView(_ group: GlobalSearch.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.text(0.42))
                Text(group.recordingTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.85))
                    .lineLimit(1)
                Text(String(localized: "\(group.hitCount) 处"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.text(0.4))
                Spacer()
            }

            ForEach(group.results.prefix(8)) { result in
                Button {
                    globalJumpTarget = result
                } label: {
                    HStack(alignment: .top, spacing: 7) {
                        Text(formatDuration(result.time))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.45))
                            .frame(width: 40, alignment: .leading)
                            .padding(.top, 1)
                        Text(result.context)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.78))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 2)
                        if globalMode == .fuzzy && result.score < 1 {
                            Text(String(format: "%.0f%%", result.score * 100))
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.text(0.45))
                        }
                        if globalSortMode == .semantic, result.semanticScore > 0 {
                            Text(String(format: "%.0f%%", result.semanticScore * 100))
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.text(0.4))
                        }
                        Image(systemName: "arrow.right.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.3))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Theme.surface(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if group.hitCount > 8 {
                Text(String(localized: "还有 \(group.hitCount - 8) 处…"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
                    .padding(.leading, 47)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 11)
        .background(Theme.surface(0.03), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// 发送全局搜索结果到 Notion
    private func sendGlobalToNotion() {
        guard !globalGroups.isEmpty else { return }
        Task {
            do {
                try await Integrations.shared.sendSearchResultsToNotion(groups: globalGroups,
                                                                        query: query)
                showToast(String(localized: "已发送到 Notion"))
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    /// 发送全局搜索结果到飞书
    private func sendGlobalToFeishu() {
        guard !globalGroups.isEmpty else { return }
        Task {
            do {
                try await Integrations.shared.sendSearchResultsToFeishu(groups: globalGroups,
                                                                        query: query)
                showToast(String(localized: "已发送到飞书"))
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    /// 导出全局搜索结果
    private func exportGlobalResults(_ format: SearchResultExporter.Format) {
        do {
            let url = try SearchResultExporter.write(groups: globalGroups,
                                                     query: query,
                                                     format: format,
                                                     htmlTheme: htmlTheme)
            shareFile(url)
            showToast(String(localized: "已导出搜索结果"))
        } catch {
            showToast(error.localizedDescription)
        }
    }

    /// 按来源筛选后的全局搜索分组
    private var filteredGlobalGroups: [GlobalSearch.Group] {
        guard let rid = globalSourceFilter else { return globalGroups }
        return globalGroups.filter { $0.recordingID == rid }
    }

    /// 全局搜索计算（后台线程，避免卡顿）
    private func recomputeGlobal() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard globalSearchMode, !q.isEmpty else {
            globalGroups = []
            globalBusy = false
            return
        }
        let mode = globalMode
        let cs = globalCaseSensitive
        let sortMode = globalSortMode
        let recordings = store.recordings
        globalBusy = true
        Task.detached(priority: .userInitiated) {
            let groups = GlobalSearch.search(query: q,
                                             recordings: recordings,
                                             mode: mode,
                                             caseSensitive: cs)
            let finalGroups: [GlobalSearch.Group]
            if sortMode == .semantic {
                finalGroups = GlobalSearch.sortBySemantic(groups,
                                                     query: q,
                                                     isSemanticAvailable: SemanticSearch.isAvailable)
            } else {
                finalGroups = groups
            }
            await MainActor.run {
                self.globalGroups = finalGroups
                self.globalBusy = false
            }
        }
    }

    private var listContent: some View {
        let groups = groupedRecordings
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if manualReorderEnabled {
                    manualOrderHint
                }
                ForEach(groups, id: \.0) { group in
                    Text(group.0)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.35))
                        .padding(.leading, 4)
                        .padding(.top, 6)

                    ForEach(group.1) { rec in
                        #if os(iOS)
                        if selectMode {
                            interactiveRecordingRow(rec)
                        } else {
                            SwipeRow(pinTitle: rec.pinned ? "取消置顶" : "置顶",
                                     pinColor: Color.orange.opacity(0.9),
                                     onPin: { store.togglePin(rec) },
                                     onDelete: { pendingDelete = rec }) {
                                interactiveRecordingRow(rec)
                            }
                        }
                        #else
                        interactiveRecordingRow(rec)
                        #endif
                    }
                }
                if groups.isEmpty {
                    Text("没有匹配的录音")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.4))
                        .padding(.top, 30)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            // 拖到列表空白处松手时清掉拖拽状态，避免行一直保持半透明
            .onDrop(of: [.fileURL, .text], isTargeted: nil) { _ in
                draggingID = nil
                dropTargetID = nil
                return false
            }
        }
    }

    /// 手动排序时临时关闭「拖动窗口背景移动窗口」，
    /// 否则 AppKit 会把行拖拽识别成移动窗口。
    private func updateWindowDragPolicy() {
        #if os(macOS)
        let allowWindowDrag = sortOrder != .manual
        for w in NSApp.windows where w.title == "AI录音" {
            w.isMovableByWindowBackground = allowWindowDrag
        }
        #endif
    }

    /// 手动排序是否可用：只在未筛选的完整列表里允许拖动，避免筛选状态下顺序错乱
    private var manualReorderEnabled: Bool {
        sortOrder == .manual
            && !showingTrash
            && !selectMode
            && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && filterTag == nil
            && filterSpeaker == nil
    }

    private var manualOrderHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.draw")
                .font(.system(size: 10, weight: .medium))
            Text("拖动任意一行调整顺序，顺序会自动保存")
                .font(.system(size: 10))
            Spacer(minLength: 6)
            Button {
                store.clearManualOrder()
                withAnimation(.easeOut(duration: 0.2)) { sortOrder = .date }
                showToast(String(localized: "已恢复按时间排序"))
            } label: {
                Text("按时间重排")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Theme.text(0.4))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    @ObservedObject private var preview = PreviewPlayer.shared

    @ViewBuilder
    private func interactiveRecordingRow(_ rec: RecordingStore.Recording) -> some View {
        if manualReorderEnabled {
            recordingRow(rec)
                .opacity(draggingID == rec.id ? 0.35 : 1)
                .overlay(alignment: .top) {
                    if dropTargetID == rec.id, draggingID != rec.id {
                        Capsule()
                            .fill(theme.accent)
                            .frame(height: 2)
                            .padding(.horizontal, 2)
                            .offset(y: -5)
                    }
                }
                .onDrag {
                    withAnimation(.easeOut(duration: 0.12)) { draggingID = rec.id }
                    dropTargetID = nil
                    // 优先给文件载荷：手动排序时也能直接拖到访达导出
                    return NSItemProvider(contentsOf: rec.url)
                        ?? NSItemProvider(object: rec.id.uuidString as NSString)
                }
                .onDrop(of: [.fileURL, .text], delegate: ManualReorderDropDelegate(
                    targetID: rec.id,
                    targetPinned: rec.pinned,
                    draggingID: draggingID,
                    draggingPinned: draggingID.flatMap { id in
                        store.recordings.first(where: { $0.id == id })?.pinned
                    },
                    onTarget: { target in
                        if dropTargetID != target { dropTargetID = target }
                    },
                    onDrop: { id in
                        moveManualOrder(dragging: id, to: rec.id)
                        return true
                    }
                ))
        } else {
            #if os(macOS)
            // 拖到访达 / 其它 App 直接导出音频文件（手动排序时让位给重排拖拽）
            recordingRow(rec)
                .draggable(rec.url) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accent)
                        Text(rec.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.text(0.8))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Theme.hairline, lineWidth: 1)
                    )
                }
            #else
            recordingRow(rec)
            #endif
        }
    }

    /// 把拖动行移动到目标行位置，并立刻写入持久化顺序
    private func moveManualOrder(dragging: UUID, to target: UUID) {
        var items = sortedItems
        guard let from = items.firstIndex(where: { $0.id == dragging }),
              let to = items.firstIndex(where: { $0.id == target }),
              from != to,
              items[from].pinned == items[to].pinned else {
            draggingID = nil
            dropTargetID = nil
            return
        }
        let item = items.remove(at: from)
        items.insert(item, at: to)
        store.setManualOrder(items)
        withAnimation(.easeOut(duration: 0.18)) {
            draggingID = nil
            dropTargetID = nil
        }
    }

    @ViewBuilder
    private func recordingRow(_ rec: RecordingStore.Recording) -> some View {
        RecordingRow(
            recording: rec,
            waveform: store.thumbnails[rec.id],
            selectMode: selectMode,
            isSelected: selection.contains(rec.id) || macPreviewID == rec.id,
            showsReorderGrip: manualReorderEnabled,
            onOpen: { selected = rec },
            onOpenInNewWindow: {
                #if os(macOS)
                PlayerWindowManager.shared.open(recording: rec, store: store)
                #endif
            },
            onTap: {
                #if os(macOS)
                // Mac：⌘ 点击切换选中、⇧ 点击连选，自动进入多选模式
                let flags = NSEvent.modifierFlags
                if flags.contains(.command) {
                    if !selectMode { selectMode = true }
                    if selection.contains(rec.id) { selection.remove(rec.id) }
                    else { selection.insert(rec.id) }
                    macPreviewID = rec.id
                    return
                }
                if flags.contains(.shift), selectMode {
                    extendMacSelection(to: rec)
                    return
                }
                #endif
                if selectMode {
                    if selection.contains(rec.id) { selection.remove(rec.id) }
                    else { selection.insert(rec.id) }
                } else {
                    #if os(macOS)
                    // 双栏模式下单击只切换右侧预览，双击或「打开」按钮才进播放页
                    if !showingTrash,
                       !(globalSearchMode && !query.trimmingCharacters(in: .whitespaces).isEmpty) {
                        withAnimation(.easeOut(duration: 0.15)) { macPreviewID = rec.id }
                    } else {
                        selected = rec
                    }
                    #else
                    selected = rec
                    #endif
                }
            },
            onDelete: { pendingDelete = rec },
            onRename: {
                renaming = rec
                renameText = rec.title
            },
            onTogglePin: { store.togglePin(rec) },
            onExportAudio: { exportAudio(rec) },
            onExportSubtitle: { exportSubtitleWithFormat(rec) },
            onAddTag: { tagTarget = rec },
            onMove: {
                moveTargetIDs = [rec.id]
                showBatchMoveSheet = true
            },
            folderName: rec.folderID.flatMap { id in store.folders.first(where: { $0.id == id })?.name },
            previewState: preview.rowState(for: rec.id),
            onPreviewTap: {
                preview.toggle(url: rec.url, id: rec.id)
            },
            onPreviewSeek: { fraction in
                preview.seek(fraction: fraction, id: rec.id)
            }
        )
    }

    private var sortedItems: [RecordingStore.Recording] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)

        var items: [RecordingStore.Recording]
        if semanticMode && !q.isEmpty {
            let candidates = store.recordings.filter {
                !($0.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            items = candidates.sorted {
                (semanticScores[$0.id] ?? -1) > (semanticScores[$1.id] ?? -1)
            }
        } else {
            items = store.filtered(query)
        }

        if let tag = filterTag {
            items = items.filter { $0.tags.contains(tag) }
        }

        // 组织视图过滤：文件夹 / 未归档 / 智能收藏夹
        if let target = browseTarget {
            switch target {
            case .folder(let id):
                items = items.filter { $0.folderID == id }
            case .smart(let id):
                if let sf = store.smartFolders.first(where: { $0.id == id }) {
                    let hit = Set(SmartFolderEngine.filter(recordings: items, by: sf.rule).map(\.id))
                    items = items.filter { hit.contains($0.id) }
                }
            }
        }

        if let spk = filterSpeaker {
            items = items.filter { rec in
                rec.segments.contains { $0.speaker == spk }
            }
        }

        if semanticMode && !q.isEmpty { return items }

        switch sortOrder {
        case .date: return items.sorted { $0.createdAt > $1.createdAt }
        case .duration: return items.sorted { $0.duration > $1.duration }
        case .size: return items.sorted { $0.byteSize > $1.byteSize }
        case .manual:
            return items.sorted { a, b in
                // 置顶始终在普通录音之前
                if a.pinned != b.pinned { return a.pinned }
                switch (a.manualOrder, b.manualOrder) {
                case let (x?, y?):
                    if x != y { return x < y }
                case (nil, .some):
                    return true   // 新录音还没手动排过，先放最前
                case (.some, nil):
                    return false
                default:
                    break
                }
                return a.createdAt > b.createdAt
            }
        }
    }

    private var groupedRecordings: [(String, [RecordingStore.Recording])] {
        let items = sortedItems
        guard !items.isEmpty else { return [] }

        // 手动排序：取消日期分组，否则拖拽跨组会破坏顺序
        if sortOrder == .manual {
            var manualGroups: [(String, [RecordingStore.Recording])] = []
            let pinned = items.filter { $0.pinned }
            if !pinned.isEmpty { manualGroups.append(("置顶", pinned)) }
            let rest = items.filter { !$0.pinned }
            if !rest.isEmpty { manualGroups.append(("自定义顺序", rest)) }
            return manualGroups
        }

        var groups: [(String, [RecordingStore.Recording])] = []
        let pinned = items.filter { $0.pinned }
        if !pinned.isEmpty { groups.append(("置顶", pinned)) }

        let rest = items.filter { !$0.pinned }
        var buckets: [(String, [RecordingStore.Recording])] = []
        for item in rest {
            let key = dayLabel(item.createdAt)
            if let idx = buckets.firstIndex(where: { $0.0 == key }) {
                buckets[idx].1.append(item)
            } else {
                buckets.append((key, [item]))
            }
        }
        return groups + buckets
    }

    private func dayLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        if let week = cal.date(byAdding: .day, value: -7, to: Date()), date > week {
            return "最近 7 天"
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }

    private var trashContent: some View {
        VStack(spacing: 0) {
            if store.trash.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "trash")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.text(0.14))
                    Text("回收站是空的")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text(0.5))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Spacer()
                    Button { store.emptyTrash() } label: {
                        Label("清空回收站", systemImage: "trash.slash")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.red.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.trash) { rec in
                            TrashRow(recording: rec, waveform: store.thumbnails[rec.id]) {
                                if !store.restore(rec) {
                                    showToast(store.saveErrorMessage ?? String(localized: "恢复失败"))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            #if os(iOS)
            PulsingIcon(systemName: "waveform.and.mic", size: 56)
            #else
            Image(systemName: "waveform.and.mic")
                .font(.system(size: 52))
                .foregroundStyle(Theme.text(0.16))
            #endif
            Text("还没有录音")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text(0.8))
            #if os(macOS)
            Text("点击麦克风开始，或把音频文件拖到这里")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.4))
            #else
            Text("点麦克风开始，或把音频文件拖到这里")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.4))
            #endif
            Button { importing = true } label: {
                Label("导入音频", systemImage: "arrow.down.doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text(0.85))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.surface(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .strokeBorder(theme.accent.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 26))
                    Text("松开导入")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.text())
            )
            .padding(14)
            .allowsHitTesting(false)
    }

    // MARK: - 拖拽导入
    private func handleDrop(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            Task {
                let before = Set(store.recordings.map(\.id))
                let n = await store.importMedia(urls: urls)
                store.autoTranscribeAfterImport(store.recordings.filter { !before.contains($0.id) })
                showToast(n > 0 ? String(localized: "已导入 \(n) 个音视频") : String(localized: "没有可导入的音视频"))
            }
        }
    }

    // MARK: - 批量动作
    private func batchTranscribe() {
        let targets = store.recordings.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        let nonApple = ASRRouter.useNonApple
        if nonApple && ASRRouter.isProbablyOffline {
            showToast(String(localized: "当前无网络，请切到 Apple 本地引擎"))
            return
        }
        Task {
            var done = 0
            for rec in targets {
                batchBusy = String(localized: "转写中 \(done + 1)/\(targets.count)")
                if nonApple {
                    if let text = try? await ASRRouter.transcribe(url: rec.url), !text.isEmpty {
                        store.setTranscript(text, segments: [TranscriptSegment(time: 0, text: text)], for: rec)
                        done += 1
                    }
                } else if let output = try? await transcriber.transcribe(url: rec.url) {
                    store.setTranscript(output.text, segments: output.segments, for: rec)
                    done += 1
                }
            }
            batchBusy = nil
            showToast(String(localized: "已转写 \(done) 条"))
        }
    }

    private func batchExport() {
        #if os(macOS)
        guard let dir = ExportHelper.askFolder() else { return }
        let targets = store.recordings.filter { selection.contains($0.id) }
        var count = 0
        for rec in targets {
            let audioDest = uniqueURL(dir.appendingPathComponent(rec.url.lastPathComponent))
            if (try? ExportHelper.exportAudio(recording: rec, to: audioDest)) != nil { count += 1 }
            if !rec.segments.isEmpty {
                let srtDest = uniqueURL(dir.appendingPathComponent(rec.baseName).appendingPathExtension("srt"))
                _ = try? ExportHelper.exportSubtitle(recording: rec, to: srtDest)
            }
        }
        showToast(String(localized: "已导出 \(count) 个文件到所选文件夹"))
        #endif
    }

    /// iOS 分享文件（macOS 直接在访达中显示）
    private func shareFile(_ url: URL) {
        #if os(iOS)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.windows.first?
            .rootViewController?.present(vc, animated: true)
        #else
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    /// 批量导出「多维表格 CSV」：一行一条录音，列对应字段
    private func batchExportCSV() {        let targets = store.recordings.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        #if os(macOS)
        guard let dir = ExportHelper.askFolder() else { return }
        let dest = uniqueURL(dir.appendingPathComponent("会议纪要台账.csv"))
        do {
            try TableCSVExporter.write(records: targets, to: dest)
            showToast(String(localized: "已导出 \(targets.count) 条到表格"))
            ExportHelper.reveal(dest)
        } catch {
            showToast(error.localizedDescription)
        }
        #else
        // iOS：生成到临时目录后走分享面板
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("会议纪要台账.csv")
        do {
            try TableCSVExporter.write(records: targets, to: dest)
            shareFile(dest)
            showToast(String(localized: "已导出 \(targets.count) 条到表格"))
        } catch {
            showToast(error.localizedDescription)
        }
        #endif
    }

    private func batchDelete() {
        let targets = store.recordings.filter { selection.contains($0.id) }
        let summary = BatchOutcome.run(targets, action: { store.delete($0) },
                                       errorMessage: { store.saveErrorMessage })
        selection.removeAll()
        selectMode = false
        // 部分失败要说清楚数量，不能一律报「已移到回收站」
        showToast(BatchOutcome.text(summary,
                                    successText: String(localized: "已移到回收站"),
                                    failurePrefix: String(localized: "已移入")))
    }

    private func batchMerge() {
        let targets = store.recordings
            .filter { selection.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }
        guard targets.count >= 2 else {
            showToast(String(localized: "至少选择两条录音才能合并"))
            return
        }
        batchBusy = String(localized: "合并中…")
        Task {
            defer { batchBusy = nil }
            do {
                let merged = try await AudioEditor.merge(urls: targets.map(\.url))
                let title = "合并 \(targets.count) 段 · \(mergeTimestamp())"
                if store.merge(targets, mergedURL: merged, title: title) != nil {
                    selection.removeAll()
                    selectMode = false
                    showToast(String(localized: "已合并为一条录音"))
                } else {
                    showToast(String(localized: "合并失败"))
                }
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func mergeTimestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: Date())
    }

    private func batchAutoName() {
        let targets = store.recordings.filter { selection.contains($0.id) }
        var n = 0
        for rec in targets where !(rec.transcript?.isEmpty ?? true) {
            store.applyAutoTitle(rec)
            n += 1
        }
        selection.removeAll()
        selectMode = false
        showToast(String(localized: "已自动命名 \(n) 条"))
    }

    private func autoTagTopics() {
        let items = store.recordings.filter {
            !($0.transcript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        guard !items.isEmpty else {
            showToast(String(localized: "需要先转写一些录音"))
            return
        }
        let tuples = items.map { ($0.id, $0.transcript ?? "") }
        Task.detached(priority: .userInitiated) {
            let clusters = TopicClusterer.cluster(tuples)
            await MainActor.run {
                guard !clusters.isEmpty else {
                    self.showToast(String(localized: "主题聚类失败（需要更多转写内容）"))
                    return
                }
                for (label, ids) in clusters {
                    for id in ids {
                        if let rec = self.store.recordings.first(where: { $0.id == id }) {
                            self.store.addTag(label, for: rec)
                        }
                    }
                }
                self.showToast(String(localized: "已按主题打了 \(clusters.count) 个标签"))
            }
        }
    }

    private func runPipeline() {
        let targets = store.recordings.filter { selection.contains($0.id) }
        guard !targets.isEmpty else { return }
        var dir: URL?
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出 Markdown 到（可取消）"
        if panel.runModal() == .OK { dir = panel.url }
        #endif
        selection.removeAll()
        selectMode = false
        Task {
            let done = await SmartPipeline.processBatch(targets, store: store) { p in
                batchBusy = p
            }
            if let dir {
                for rec in targets {
                    guard let t = rec.transcript, !t.isEmpty else { continue }
                    let s = SummaryEngine.summarize(text: t, duration: rec.duration)
                    let md = DocumentExporter.markdown(title: rec.title, createdAt: rec.createdAt,
                                                       duration: rec.duration, transcript: t, summary: s,
                                                       template: SummaryTemplateStore.shared.current)
                    try? DocumentExporter.exportMarkdown(md, to: dir.appendingPathComponent(rec.baseName + ".md"))
                }
            }
            batchBusy = nil
            showToast(String(localized: "智能处理完成 \(done) 条"))
        }
    }

    private func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var i = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent()
                .appendingPathComponent("\(base)-\(i)")
                .appendingPathExtension(ext)
            i += 1
        }
        return candidate
    }

    // MARK: - 单条导出
    private func exportAudio(_ rec: RecordingStore.Recording) {
        #if os(macOS)
        guard let dest = ExportHelper.askAudioDestination(defaultName: rec.baseName,
                                                          ext: rec.url.pathExtension) else { return }
        do {
            try ExportHelper.exportAudio(recording: rec, to: dest)
            showToast(String(localized: "已导出音频"))
            ExportHelper.reveal(dest)
        } catch {
            showToast(error.localizedDescription)
        }
        #endif
    }

    private func exportSubtitle(_ rec: RecordingStore.Recording) {
        #if os(macOS)
        guard let t = rec.transcript, !t.isEmpty else {
            showToast(String(localized: "这条录音还没有转写内容"))
            return
        }
        // 有分段才能导出字幕类格式
        let ext = rec.segments.isEmpty ? "txt" : "srt"
        guard let dest = ExportHelper.askSubtitleDestination(defaultName: rec.baseName, ext: ext) else { return }
        do {
            try ExportHelper.exportSubtitle(recording: rec, to: dest)
            showToast(String(localized: "已导出字幕"))
            ExportHelper.reveal(dest)
        } catch {
            showToast(error.localizedDescription)
        }
        #endif
    }

    /// 按指定格式导出字幕
    private func exportSubtitle(_ rec: RecordingStore.Recording, format: SubtitleFormat) {
        #if os(macOS)
        guard let dest = ExportHelper.askSubtitleDestination(defaultName: rec.baseName, ext: format.ext) else { return }
        do {
            switch format {
            case .srt:
                try ExportHelper.exportSubtitle(recording: rec, to: dest)
            case .vtt:
                try ExportHelper.exportSubtitle(recording: rec, to: dest)
            case .groupedText:
                let text = ExportHelper.groupedText(from: rec.segments)
                guard !text.isEmpty else { throw ExportHelper.ExportError.noTranscript }
                try text.write(to: dest, atomically: true, encoding: .utf8)
            }
            showToast(String(localized: "已导出 \(format.label)"))
            ExportHelper.reveal(dest)
        } catch {
            showToast(error.localizedDescription)
        }
        #endif
    }

    /// 字幕格式选择（macOS）：SRT / VTT / 按说话人分组文本
    private func exportSubtitleWithFormat(_ rec: RecordingStore.Recording) {
        #if os(macOS)
        guard !rec.segments.isEmpty else {
            exportSubtitle(rec)
            return
        }
        subtitleFormatTarget = rec
        #endif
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
}

// MARK: - 全局搜索打开播放页

/// UUID 包装：sheet(item:) 需要 Identifiable
private struct MacPlayerTarget: Identifiable {
    let id: UUID
}

private struct MacPlayerRouteModifier: ViewModifier {
    let store: RecordingStore
    @Binding var targetID: UUID?
    @Binding var seekTime: Double

    private var target: Binding<MacPlayerTarget?> {
        Binding(
            get: { targetID.map { MacPlayerTarget(id: $0) } },
            set: { targetID = $0?.id }
        )
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .macOpenPlayer)) { note in
                guard let payload = note.object as? [String: Any],
                      let id = payload["id"] as? UUID,
                      store.recordings.contains(where: { $0.id == id }) else { return }
                seekTime = payload["time"] as? Double ?? 0
                targetID = id
            }
            .sheet(item: target) { item in
                if let rec = store.recordings.first(where: { $0.id == item.id }) {
                    PlayerView(recording: rec, initialSeekTime: seekTime)
                        .environmentObject(store)
                }
            }
    }
}

// MARK: - 普通行

private struct RecordingRow: View {
    let recording: RecordingStore.Recording
    let waveform: [Float]?
    let selectMode: Bool
    let isSelected: Bool
    /// 手动排序模式下显示拖拽手柄
    var showsReorderGrip: Bool = false
    /// 双击打开（macOS 双栏模式下用于进播放页）
    var onOpen: (() -> Void)? = nil
    /// 在新窗口打开（macOS 多窗口对照）
    var onOpenInNewWindow: (() -> Void)? = nil
    var onTap: () -> Void
    var onDelete: () -> Void
    var onRename: () -> Void
    var onTogglePin: () -> Void
    var onExportAudio: () -> Void
    var onExportSubtitle: () -> Void
    var onAddTag: () -> Void
    /// 移动到文件夹（右键菜单）
    var onMove: (() -> Void)? = nil
    /// 归属文件夹名（行内小标识；nil = 未归档不显示）
    var folderName: String? = nil
    /// 列表内试听：点缩略波形起播/暂停；nil = 该行不在试听
    var previewState: PreviewPlayer.RowState? = nil
    /// 点缩略波形（toggle 试听）
    var onPreviewTap: (() -> Void)? = nil
    /// 试听 seek
    var onPreviewSeek: ((Double) -> Void)? = nil

    @State private var hovering = false
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        HStack(spacing: 12) {
            if selectMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isSelected ? theme.accent : Theme.surface(0.3))
            }

            // 缩略图块：中性底 + 主题色波形；点按试听（进度覆盖显示）
            ZStack {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.surface(0.055))
                    .frame(width: 46, height: 46)
                MiniWaveform(bars: waveform ?? Self.placeholder)
                    .frame(width: 32, height: 22)
                    .opacity(previewState?.paused == true ? 0.45 : 1)
                if let pv = previewState {
                    // 播放进度覆盖（底部细条）
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(Theme.surface(0.12))
                                .frame(height: 3)
                            Rectangle()
                                .fill(theme.accent)
                                .frame(width: geo.size.width * min(1, max(0, pv.fraction)), height: 3)
                        }
                        .frame(width: 46, height: 3)
                        .offset(y: 20)
                    }
                    .frame(width: 46, height: 46)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onPreviewTap?() }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if recording.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.45))
                    }
                    Text(recording.title)
                        .font(.scaled(13, weight: .semibold))
                        .foregroundStyle(Theme.text())
                        .lineLimit(1)
                    if let mood = recording.mood {
                        Text(mood)
                            .font(.system(size: 12))
                    }
                    if recording.transcript?.isEmpty == false {
                        Image(systemName: "text.quote")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.text(0.4))
                    }
                    if !recording.markers.isEmpty {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.text(0.4))
                    }
                }
                HStack(spacing: 5) {
                    Text(formatDuration(recording.duration))
                    Text("·")
                    Text(recording.sizeText)
                    Text("·")
                    Text(relativeDate(recording.createdAt))
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text(0.42))
                // 归属文件夹标识
                if let fname = folderName {
                    HStack(spacing: 3) {
                        Image(systemName: "folder")
                            .font(.system(size: 8, weight: .semibold))
                        Text(fname)
                            .font(.system(size: 9, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.text(0.45))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.surface(0.06), in: Capsule())
                }
                if !recording.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(recording.tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Theme.text(0.5))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Theme.surface(0.06), in: Capsule())
                        }
                    }
                }
            }

            Spacer(minLength: 6)

            if !selectMode {
                Image(systemName: showsReorderGrip ? "line.3.horizontal" : "play.circle")
                    .font(.system(size: showsReorderGrip ? 13 : 19,
                                  weight: showsReorderGrip ? .semibold : .light))
                    .foregroundStyle(Theme.text(hovering ? 0.6 : 0.3))
                    .frame(width: 20)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glass(radius: 16)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                #if os(macOS)
                if let onOpen { onOpen() } else { onTap() }
                #endif
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? theme.accent.opacity(0.7)
                               : (hovering ? Theme.surface(0.35) : Color.clear),
                    lineWidth: 1.5
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .highPriorityGesture(TapGesture().onEnded { _ in onTap() })
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contextMenu {
            Button("播放") { onTap() }
            #if os(macOS)
            Button("在新窗口打开") { onOpenInNewWindow?() }
            #endif
            Button(recording.pinned ? "取消置顶" : "置顶") { onTogglePin() }
            Button("重命名…") { onRename() }
            Button("标签…") { onAddTag() }
            Divider()
            Button("复制标题") {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(recording.title, forType: .string)
                #else
                UIPasteboard.general.string = recording.title
                #endif
            }
            if let text = recording.transcript, !text.isEmpty {
                Button("复制转写全文") {
                    #if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    #else
                    UIPasteboard.general.string = text
                    #endif
                }
            }
            Divider()
            Button("导出音频…") { onExportAudio() }
            Button("导出字幕…") { onExportSubtitle() }
            #if os(macOS)
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([recording.url])
            }
            #endif
            Divider()
            Button("移到回收站", role: .destructive) { onDelete() }
        }
    }

    private func relativeDate(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale.current
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }

    private static let placeholder: [Float] = [
        0.22, 0.58, 0.34, 0.82, 0.46, 0.92, 0.38, 0.64,
        0.28, 0.74, 0.5, 0.86, 0.36, 0.6, 0.44, 0.2
    ]
}

// MARK: - 回收站行

private struct TrashRow: View {
    let recording: RecordingStore.Recording
    let waveform: [Float]?
    var onRestore: () -> Void

    /// 剩余保留天数（nil = 永久保留或无删除时间）
    private var remainingDays: Int? {
        TrashPolicy.remainingDays(trashedAt: recording.trashedAt,
                                  retentionDays: RecordingStore.trashRetentionDays)
    }

    var body: some View {
        HStack(spacing: 14) {
            MiniWaveform(bars: waveform ?? [])
                .frame(width: 44, height: 28)
                .opacity(0.45)

            VStack(alignment: .leading, spacing: 3) {
                Text(recording.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text(0.75))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(formatDuration(recording.duration)) · \(recording.sizeText)")
                    if let remain = remainingDays {
                        Text(remain == 0 ? "即将清理"
                             : "\(remain) 天后清理")
                            .foregroundStyle(remain == 0 ? Color.red.opacity(0.8) : Theme.text(0.35))
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text(0.35))
            }

            Spacer()

            Button(action: onRestore) {
                Label("恢复", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.surface(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glass(radius: 14, highlight: 0.5, shadowOpacity: 0.15)
    }
}

// MARK: - 小波形

private struct MiniWaveform: View {
    let bars: [Float]

    /// 缩略图最多 16 根：再多就糊成一团，失去形状
    private var values: [Float] {
        guard bars.count > 16 else { return bars }
        let step = Double(bars.count) / 16
        return (0..<16).map { i in
            let start = min(bars.count - 1, Int(Double(i) * step))
            let end = min(bars.count, max(start + 1, Int(Double(i + 1) * step)))
            let slice = bars[start..<end]
            return slice.reduce(0, +) / Float(slice.count)
        }
    }

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let count = values.count
            let slot = size.width / CGFloat(count)
            let width = max(1.5, slot * 0.55)

            for (i, v) in values.enumerated() {
                let level = Double(min(1, max(0, v)))
                let h = max(2.0, CGFloat(level) * size.height)
                let x = CGFloat(i) * slot + (slot - width) / 2
                let rect = CGRect(x: x, y: (size.height - h) / 2, width: width, height: h)
                context.fill(
                    RoundedRectangle(cornerRadius: width / 2).path(in: rect),
                    with: .color(Theme.text(0.26 + 0.2 * level))
                )
            }
        }
    }
}

// MARK: - 标签编辑弹窗

struct TagEditorView: View {
    @ObservedObject private var theme = Theme.shared
    let recording: RecordingStore.Recording
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var newTag = ""

    private var currentTags: [String] {
        store.recordings.first(where: { $0.id == recording.id })?.tags ?? recording.tags
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("标签 · \(recording.title)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text())
                    .lineLimit(1)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.text(0.4))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                TextField("新标签", text: $newTag)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Theme.surface(0.06), in: Capsule())
                    .onSubmit { addCurrent() }
                Button { addCurrent() } label: {
                    Text("添加")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(theme.accent.opacity(0.8), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !currentTags.isEmpty {
                FlowRow(spacing: 6) {
                    ForEach(currentTags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text(tag).font(.system(size: 13, weight: .semibold))
                            Button {
                                store.removeTag(tag, for: recording)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(Theme.text())
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(theme.accent.opacity(0.3)))
                    }
                }
            }

            let suggestions = store.allTags.filter { !currentTags.contains($0) }
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已有标签")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text(0.4))
                    FlowRow(spacing: 6) {
                        ForEach(suggestions, id: \.self) { tag in
                            Button {
                                store.addTag(tag, for: recording)
                            } label: {
                                Text(tag)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.text(0.7))
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(Capsule().fill(Theme.surface(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Spacer()
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 380, height: 340)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
        .background(AppCanvasBackground())
    }

    private func addCurrent() {
        let t = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.addTag(t, for: recording)
        newTag = ""
    }
}

extension Notification.Name {
    static let demoGlobalSearch = Notification.Name("demo.globalSearch")
}
