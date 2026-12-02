import SwiftUI

/// 2.0 设置面板（分类子页：通用 / 转写与AI / 同步与集成）
struct SettingsView: View {
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var recorder: AudioRecorder
    @ObservedObject private var theme = Theme.shared
    @Namespace private var glassNS
    @ObservedObject private var privacy = PrivacyLock.shared
    @ObservedObject private var webdav = WebDAVSync.shared
    @ObservedObject private var llm = LLMSettings.shared
    @ObservedObject private var integrations = Integrations.shared
    @ObservedObject private var feishuAPI = FeishuAPI.shared
    @ObservedObject private var hotwords = HotwordStore.shared
    @ObservedObject private var customTemplates = CustomTemplates.shared
    @ObservedObject private var xf = XFYunASR.shared
    @ObservedObject private var customASR = CustomASR.shared
    @ObservedObject private var templateStore = SummaryTemplateStore.shared
    /// 正在编辑的模板（nil = 新建）
    @State private var editingTemplate: SummaryTemplate?
    @State private var showTemplateEditor = false
    @State private var importingTemplate = false
    @State private var exportingTemplates = false
    // 标记分组管理
    @ObservedObject private var groupStore = MarkerGroupStore.shared
    @State private var newGroupName = ""
    @State private var editingGroup: MarkerGroup?
    @State private var groupNameDraft = ""
    /// 回收站保留期（天；0 = 永久）
    @State private var trashRetention: Int = RecordingStore.trashRetentionDays
    private let trashRetentionOptions = [0, 7, 30, 90]
    @State private var groupToDelete: MarkerGroup?
    @ObservedObject private var localASR = LocalASR.shared
    @State private var tplName = ""
    @State private var tplInstruction = ""
    /// 专业词库输入框
    @State private var hotwordInput = ""
    /// 场景预设管理
    @State private var showSceneManager = false
    /// Mac 分栏：点击左侧索引后要滚动到的分组锚点
    @State private var scrollTarget: String?
    @State private var webdavPassword = ""
    @State private var llmTestStatus = ""
    @AppStorage("settings.weeklyDigest") private var digestEnabled = false
    @State private var category = {
        // 开发预览：--settings-cat ai|sync 直接进入对应分类
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--settings-cat"), i + 1 < args.count {
            switch args[i + 1] {
            case "ai": return 1
            case "sync": return 2
            default: return 0
            }
        }
        return 0
    }()
    @State private var keywordInput = ""
    @State private var markerKeywords: [String] = KeywordMarkerPrefs.keywords
    @State private var markerCooldown: Double = KeywordMarkerPrefs.cooldown

    @AppStorage("settings.themeAccent") private var themeAccent = "pink"   // 仅用于读取当前值，写入统一走 Theme.shared
    @AppStorage("settings.autoTranscribe") private var autoTranscribe = false
    @AppStorage("settings.autoSmart") private var autoSmart = false
    @AppStorage("settings.showWaveform") private var showWaveform = true

    var body: some View {
        VStack(spacing: 0) {
            // 标题栏
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("设置")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text())
                Text("v4.5 · 本地优先")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.35))
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 14)

            #if os(macOS)
            macSettingsBody
            #else
            categoryPicker
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    switch category {
                    case 0: generalSections
                    case 1: aiSections
                    default: syncSections
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .onAppear {
                // 开发预览：--demo-groups 直接滚到标记分组区
                if CommandLine.arguments.contains("--demo-groups") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        withAnimation(.easeOut(duration: 0.3)) {
                            proxy.scrollTo("markerGroups", anchor: .top)
                        }
                    }
                }
            }
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppCanvasBackground())
        .sheet(isPresented: $showTemplateEditor) {
            TemplateEditorSheet(store: templateStore, editing: editingTemplate)
        }
        .sheet(isPresented: $importingTemplate) {
            TemplateImportSheet(store: templateStore)
        }
        .sheet(isPresented: $exportingTemplates) {
            TemplateShareSheet(store: templateStore, templates: templateStore.allTemplates)
        }
        .sheet(isPresented: $showSceneManager) {
            ScenePresetManagerView()
        }
        .onChange(of: trashRetention) { _, newValue in
            RecordingStore.trashRetentionDays = newValue
        }
        .onChange(of: editingTemplate) { _, newValue in
            if newValue != nil { showTemplateEditor = true }
        }
    }

    /// 导出单个模板
    private func exportTemplate(_ t: SummaryTemplate) {
        do {
            let url = try templateStore.writeExportFile([t])
            shareFile(url)
        } catch {
            // 导出失败时静默处理（设置页无 toast 通道）
            print("导出模板失败：\(error)")
        }
    }

    /// 导出全部模板（内置 + 自定义）
    private func exportAllTemplates() {
        do {
            let url = try templateStore.writeExportFile(templateStore.allTemplates)
            shareFile(url)
        } catch {
            print("导出模板失败：\(error)")
        }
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

    // MARK: - 分类切换
    #if os(macOS)
    /// Mac：左侧分类索引 + 右侧内容，分组标题可点击跳转
    private var macSettingsBody: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(Self.macGroups.enumerated()), id: \.offset) { _, group in
                        Text(LocalizedStringKey(group.0))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.text(0.3))
                            .padding(.horizontal, 10)
                            .padding(.top, 14)
                            .padding(.bottom, 4)

                        ForEach(group.1, id: \.self) { item in
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    category = item.category
                                    scrollTarget = item.anchor
                                }
                            } label: {
                                Text(LocalizedStringKey(item.title))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(category == item.category && scrollTarget == item.anchor
                                                     ? theme.accent
                                                     : Theme.text(0.62))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(category == item.category && scrollTarget == item.anchor
                                                  ? theme.accent.opacity(0.1)
                                                  : .clear)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .frame(width: 190)
            .background(Theme.card)

            Rectangle()
                .fill(Theme.cardBorder)
                .frame(width: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        switch category {
                        case 0: generalSections
                        case 1: aiSections
                        default: syncSections
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(target, anchor: .top)
                    }
                    scrollTarget = nil
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct MacGroupItem: Hashable {
        let title: String
        let anchor: String
        let category: Int
    }

    /// 分类索引：与设置页内的分组一一对应
    private static let macGroups: [(String, [MacGroupItem])] = [
        ("通用", [
            MacGroupItem(title: "外观", anchor: "sec.appearance", category: 0),
            MacGroupItem(title: "录音", anchor: "sec.record", category: 0),
            MacGroupItem(title: "关键词自动打点", anchor: "sec.keywords", category: 0),
            MacGroupItem(title: "标记分组", anchor: "sec.groups", category: 0),
            MacGroupItem(title: "存储", anchor: "sec.storage", category: 0),
            MacGroupItem(title: "隐私", anchor: "sec.privacy", category: 0),
            MacGroupItem(title: "关于", anchor: "sec.about", category: 0),
            MacGroupItem(title: "场景预设", anchor: "sec.scenes", category: 0)
        ]),
        ("转写与 AI", [
            MacGroupItem(title: "转写", anchor: "sec.transcribe", category: 1),
            MacGroupItem(title: "专业词库", anchor: "sec.vocab", category: 1),
            MacGroupItem(title: "AI", anchor: "sec.ai", category: 1),
            MacGroupItem(title: "纪要模板", anchor: "sec.templates", category: 1),
            MacGroupItem(title: "大模型", anchor: "sec.llm", category: 1),
            MacGroupItem(title: "自定义AI模板", anchor: "sec.customai", category: 1)
        ]),
        ("同步与集成", [
            MacGroupItem(title: "WebDAV 网盘", anchor: "sec.webdav", category: 2),
            MacGroupItem(title: "飞书应用", anchor: "sec.feishu", category: 2),
            MacGroupItem(title: "集成与报告", anchor: "sec.integrations", category: 2),
            MacGroupItem(title: "同步加密", anchor: "sec.encryption", category: 2)
        ])
    ]
    #endif

    private var categoryPicker: some View {
        HStack(spacing: 4) {
            let cats: [(String, String)] = [("通用", "gearshape"), ("转写与AI", "sparkles"), ("同步与集成", "arrow.triangle.2.circlepath")]
            ForEach(Array(cats.enumerated()), id: \.offset) { idx, c in
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { category = idx }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: c.1).font(.system(size: 11, weight: .semibold))
                        Text(LocalizedStringKey(c.0)).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(category == idx ? theme.accent : Theme.text(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if category == idx {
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
                .accessibilityLabel("\(c.0)设置")
                .accessibilityAddTraits(category == idx ? [.isSelected, .isButton] : [.isButton])
            }
        }
        .padding(5)
        .background {
            Capsule()
                .fill(Theme.surface(0.045))
                .overlay(Capsule().strokeBorder(Theme.cardBorder, lineWidth: 1))
        }
        .glassGroup(id: "settingsBar", namespace: glassNS)
    }

    // MARK: - 通用
    @ViewBuilder private var generalSections: some View {
        // 外观
        settingsSection("外观") {
            // 固定列宽 + 左对齐：17 色排成整齐网格，不因末行缺项而拉伸
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6),
                      alignment: .leading, spacing: 10) {
                ForEach(Theme.presets, id: \.name) { preset in
                    Button {
                        theme.accentName = preset.name
                    } label: {
                        Circle()
                            .fill(Theme.color(for: preset.name))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle().strokeBorder(
                                    theme.accentName == preset.name
                                        ? AnyShapeStyle(Theme.accentHairline)
                                        : AnyShapeStyle(Theme.hairline),
                                    lineWidth: theme.accentName == preset.name ? 2 : 1)
                            )
                            .overlay {
                                if theme.accentName == preset.name {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 28, height: 28)
                            .frame(maxWidth: .infinity)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(preset.label)主题")
                    .accessibilityAddTraits(theme.accentName == preset.name ? [.isSelected, .isButton] : [.isButton])
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)

            // 当前主题名（替代每格文字，避免撑高网格）
            Text(LocalizedStringKey(Theme.presets.first(where: { $0.name == theme.accentName })?.label ?? ""))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.text(0.45))
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)

            // 外观模式：跟随系统 / 浅色 / 深色
            HStack(spacing: 8) {
                appearanceButton("跟随系统", icon: "circle.lefthalf.filled", mode: .system)
                appearanceButton("浅色", icon: "sun.max.fill", mode: .light)
                appearanceButton("深色", icon: "moon.fill", mode: .dark)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .id("sec.appearance")

        // 录音
        settingsSection("录音") {
            settingsRow("录音时显示波形", icon: "waveform") {
                Toggle("", isOn: $showWaveform)
                    .labelsHidden()
                    .tint(theme.accent)
                    .accessibilityLabel("录音时显示波形")
            }
            settingsRow("录完自动转写", icon: "text.quote") {
                Toggle("", isOn: $autoTranscribe)
                    .labelsHidden()
                    .tint(theme.accent)
                    .accessibilityLabel("录完自动转写")
            }
            settingsRow("录完自动智能处理", icon: "sparkles") {
                Toggle("", isOn: $autoSmart)
                    .labelsHidden()
                    .tint(theme.accent)
                    .accessibilityLabel("录完自动智能处理")
            }
            Text("智能处理 = 转写 + 纪要 + 自动命名 + 标签 + 情绪，一键完成。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
                .fixedSize(horizontal: false, vertical: true)

            settingsRow("回收站保留期", icon: "trash.circle") {
                Picker("", selection: $trashRetention) {
                    ForEach(trashRetentionOptions, id: \.self) { d in
                        Text(d == 0 ? "永久保留" : "\(d) 天").tag(d)
                    }
                }
                .labelsHidden()
                .tint(theme.accent)
                .frame(width: 110)
            }
            Text("删除的录音先进入回收站，超过保留期后在下次启动时自动清理。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
                .fixedSize(horizontal: false, vertical: true)

            settingsRow("后台录音", icon: "record.circle") {
                Text("已开启")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text(0.5))
            }
            #if os(macOS)
            Text("关闭主窗口或切到其他 App 时录音会继续，菜单栏会显示状态。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .fixedSize(horizontal: false, vertical: true)
            #else
            Text("锁屏或切到其他 App 时录音会继续，灵动岛与锁屏会显示状态。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .fixedSize(horizontal: false, vertical: true)
            #endif
        }
        .id("sec.record")

        // 关键词自动打点
        settingsSection("关键词自动打点") {
            keywordMarkerEditor
        }
        .id("sec.keywords")

        // 标记分组
        settingsSection("标记分组") {
            markerGroupEditor
        }
        .id("sec.groups")
        .id("markerGroups")

        // 存储
        settingsSection("存储") {
            settingsRow("录音库位置", icon: "folder") {
                Text(store.isInICloudDrive ? "iCloud Drive" : "本机")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text(0.6))
            }
            #if os(macOS)
            Button {
                NSWorkspace.shared.open(store.storageFolder)
            } label: {
                HStack {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 11))
                    Text("在访达中打开录音文件夹")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(.cyan.opacity(0.8))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            #endif
        }
        .id("sec.storage")

        // 隐私
        settingsSection("隐私") {
            settingsRow("启用隐私锁", icon: "faceid") {
                Toggle("", isOn: $privacy.enabled)
                    .labelsHidden()
                    .tint(theme.accent)
                    .accessibilityLabel("启用隐私锁")
            }
            Text("开启后每次打开 App 需 \(privacy.biometryName) 解锁。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
        .id("sec.privacy")

        // 关于
        settingsSection("关于") {
            settingsRow("版本", icon: "tag") {
                Text("4.5 (45)")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.text(0.6))
                    #if os(iOS)
                    // 长按版本号 → 录音链路诊断（检查麦克风采集是否真的在出数据）
                    .onLongPressGesture(minimumDuration: 1.0) {
                        NotificationCenter.default.post(name: .showRecordSelfTest, object: nil)
                    }
                    #endif
            }
            #if os(iOS)
            Text("长按版本号可运行录音诊断（检查麦克风采集是否正常）")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.3))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            #endif
            settingsRow("数据", icon: "lock.shield") {
                Text("仅存本机 · 不上传")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green.opacity(0.7))
            }
        }
        .id("sec.about")

        // 场景预设
        settingsSection("场景预设") {
            settingsRow("管理场景预设", icon: "list.bullet.rectangle") {
                Text("\(ScenePresetStore.shared.presets.count) 个")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.text(0.6))
            }
            .contentShape(Rectangle())
            .onTapGesture { showSceneManager = true }
            Text("一键切换 AGC、自动分段、实时字幕、实时纪要、语音指令、关键词与专业词库。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
        .id("sec.scenes")
    }

    // MARK: - 转写与 AI
    @ViewBuilder private var aiSections: some View {
        Group {
        // 转写
        settingsSection("转写") {
            settingsRow("语言/方言", icon: "globe") {
                Picker("", selection: Binding(get: { TranscriptionPrefs.locale }, set: { TranscriptionPrefs.locale = $0 })) {
                    ForEach(TranscriptionPrefs.locales, id: \.id) { l in
                        Text(l.name).tag(l.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.surface(0.7))
                .accessibilityLabel("语言与方言")
            }
            settingsRow("专业领域", icon: "briefcase") {
                Picker("", selection: Binding(get: { TranscriptionPrefs.domain }, set: { TranscriptionPrefs.domain = $0 })) {
                    ForEach(DomainLexicon.domains, id: \.id) { d in
                        Text(d.name).tag(d.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.surface(0.7))
                .accessibilityLabel("专业领域")
            }
            settingsRow("转写引擎", icon: "cpu") {
                Picker("", selection: Binding(get: { TranscriptionPrefs.engine }, set: { TranscriptionPrefs.engine = $0 })) {
                    Text("Apple 本地").tag("apple")
                    Text("讯飞方言").tag("xfyun")
                    Text("自建服务器").tag("custom")
                    Text("端侧离线").tag("local")
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Theme.surface(0.7))
                .accessibilityLabel("转写引擎")
            }
            if TranscriptionPrefs.engine == "xfyun" {
                VStack(spacing: 6) {
                    TextField("讯飞 APPID", text: $xf.appId)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    SecureField("APIKey", text: $xf.apiKey)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    SecureField("APISecret", text: $xf.apiSecret)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    Text("讯飞方言大模型支持黄山话等202种方言。Key 存本机钥匙串。")
                        .font(.system(size: 11)).foregroundStyle(Theme.text(0.35))
                }
                .padding(.horizontal, 14).padding(.bottom, 8)
            }
            if TranscriptionPrefs.engine == "custom" {
                VStack(spacing: 6) {
                    TextField("服务器地址 http://192.168.1.10:7860/api/transcribe", text: $customASR.endpoint)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    SecureField("API Key（可选）", text: $customASR.apiKey)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    HStack {
                        Text("识别模型")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text(0.7))
                        Spacer()
                        Picker("", selection: $customASR.model) {
                            ForEach(CustomASR.modelOptions, id: \.id) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(Theme.surface(0.8))
                        .accessibilityLabel("识别模型")
                    }
                    Text("Fun-ASR-Nano 支持7大方言+26地区口音；Dolphin 支持22种方言。模型由你的服务器加载。")
                        .font(.system(size: 11)).foregroundStyle(Theme.text(0.35))
                }
                .padding(.horizontal, 14).padding(.bottom, 8)
            }
            if TranscriptionPrefs.engine == "local" {
                VStack(spacing: 6) {
                    HStack {
                        Text(localASR.isReady ? "模型已就绪" : "未下载模型")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(localASR.isReady ? .green.opacity(0.8) : Theme.surface(0.6))
                        Spacer()
                        Button {
                            Task { try? await localASR.downloadModels() }
                        } label: {
                            Text(localASR.isDownloading ? "下载中 \(Int(localASR.downloadProgress * 100))%" : (localASR.isReady ? "重新下载" : "下载模型"))
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text())
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(theme.accent.opacity(0.7), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(localASR.isDownloading)
                    }
                    if localASR.isDownloading {
                        ProgressView(value: localASR.downloadProgress).tint(theme.accent)
                    }
                    Text("SenseVoice-Small 端侧离线（约230MB，ANE加速）。普通话/粤语很好；黄山话等徽语精度有限。音频不出设备。")
                        .font(.system(size: 11)).foregroundStyle(Theme.text(0.35))
                }
                .padding(.horizontal, 14).padding(.bottom, 8)
            }
        }
        .id("sec.transcribe")

        // 专业词库（热词）
        settingsSection("专业词库") {
            VStack(alignment: .leading, spacing: 8) {
                Text("词库会随识别请求一起下发：讯飞会话热词、Apple 本地识别、自建服务器 hotwords 字段。方言名、人名、产品术语填这里最有效。")
                    .font(.system(size: 11)).foregroundStyle(Theme.text(0.35))
                    .fixedSize(horizontal: false, vertical: true)

                if !hotwords.words.isEmpty {
                    FlowRow(spacing: 6) {
                        ForEach(hotwords.words, id: \.self) { w in
                            HStack(spacing: 4) {
                                Text(w)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.text(0.85))
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { hotwords.remove(w) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.text(0.35))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Theme.surface(0.06), in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField("输入词，如：黄山话（可用逗号一次加多个）", text: $hotwordInput)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .onSubmit(addHotword)
                    Button(action: addHotword) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(hotwordInput.trimmingCharacters(in: .whitespaces).isEmpty
                                             ? Theme.text(0.3) : theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(hotwordInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                HStack(spacing: 10) {
                    Text("\(hotwords.usedChars)/\(HotwordStore.maxChars) 字符")
                        .font(.system(size: 11))
                        .foregroundStyle(hotwords.isFull ? .orange : Theme.text(0.35))
                    if TranscriptionPrefs.domain != "none" {
                        Button {
                            _ = hotwords.addBulk(DomainLexicon.terms(TranscriptionPrefs.domain).joined(separator: ","))
                        } label: {
                            Text("导入\(DomainLexicon.domains.first { $0.id == TranscriptionPrefs.domain }?.name ?? "")词")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    if !hotwords.words.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { hotwords.removeAll() }
                        } label: {
                            Text("清空")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.surface(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .id("sec.vocab")

        // AI
        settingsSection("AI") {
            settingsRow("本地 AI 模型", icon: "cpu") {
                AIStatusBadge()
            }
            Text("macOS 26+ 且设备支持 Apple Intelligence 时，纪要与问答使用生成式 AI；否则自动降级为本地算法。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
        }
        .id("sec.ai")

        // 纪要模板
        settingsSection("纪要模板") {
            Text("不同场景用不同的纪要结构：会议看决议与待办，访谈看对方观点与原话，复盘看改进项与下一步。可自定义并导入导出。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))
                .padding(.horizontal, 14)

            // 模板网格
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 10) {
                ForEach(templateStore.allTemplates) { t in
                    let on = templateStore.currentID == t.id
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { templateStore.currentID = t.id }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: t.icon)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(on ? Color.white : theme.accent)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(on ? theme.accent : theme.accent.opacity(0.12)))
                            Text(t.name)
                                .font(.system(size: 11, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? theme.accent : Theme.text(0.55))
                                .lineLimit(1)
                            if !t.isBuiltIn {
                                Text(String(localized: "自定义"))
                                    .font(.system(size: 8))
                                    .foregroundStyle(Theme.text(0.35))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { editingTemplate = t } label: {
                            Label(String(localized: "编辑"), systemImage: "pencil")
                        }
                        Button { exportTemplate(t) } label: {
                            Label(String(localized: "导出"), systemImage: "square.and.arrow.up")
                        }
                        if !t.isBuiltIn {
                            Button(role: .destructive) {
                                templateStore.remove(t)
                            } label: {
                                Label(String(localized: "删除"), systemImage: "trash")
                            }
                        }
                    }
                    .accessibilityAddTraits(on ? [.isSelected, .isButton] : [.isButton])
                }
            }
            .padding(.horizontal, 14)

            // 操作按钮
            HStack(spacing: 8) {
                Button { editingTemplate = nil } label: {
                    Label(String(localized: "新建模板"), systemImage: "plus.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                Button { importingTemplate = true } label: {
                    Label(String(localized: "导入"), systemImage: "square.and.arrow.down")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)

                Button { exportAllTemplates() } label: {
                    Label(String(localized: "导出全部"), systemImage: "square.and.arrow.up")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                Button { exportingTemplates = true } label: {
                    Label(String(localized: "分享 / 二维码"), systemImage: "qrcode")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            // 当前模板的分区预览
            VStack(alignment: .leading, spacing: 4) {
                Text("包含分区")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text(0.45))
                FlowRow(spacing: 6) {
                    ForEach(templateStore.current.sections) { s in
                        HStack(spacing: 3) {
                            Image(systemName: s.kind.icon)
                                .font(.system(size: 8))
                            Text(s.title)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(theme.accent.opacity(0.10), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .id("sec.templates")

        // 大模型
        settingsSection("大模型") {
            VStack(spacing: 10) {
                HStack {
                    Text("提供商")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.7))
                    Spacer()
                    Picker("", selection: $llm.provider) {
                        ForEach(LLMProvider.allCases) { p in
                            Text(p.title).tag(p)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(Theme.surface(0.8))
                    .accessibilityLabel("大模型提供商")
                }
                if llm.provider == .custom {
                    TextField("API 地址 https://…/v1", text: $llm.customBaseURL)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                if llm.provider == .custom || llm.provider == .ollama || llm.provider == .lmstudio {
                    TextField("模型名称", text: $llm.model)
                        .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                        .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    HStack {
                        Text("模型")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.text(0.7))
                        Spacer()
                        Picker("", selection: $llm.model) {
                            ForEach(llm.provider.models, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .tint(Theme.surface(0.8))
                        .accessibilityLabel("模型")
                    }
                }
                SecureField("API Key", text: $llm.apiKey)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button {
                        llmTestStatus = String(localized: "测试中…")
                        Task {
                            do {
                                let r = try await LLMClient.chat(system: "你是助手。", user: "回复「连接成功」四个字。", followOutputLanguage: false)
                                llmTestStatus = "✅ \(r.prefix(20))"
                            } catch {
                                llmTestStatus = "❌ \(error.localizedDescription)"
                            }
                        }
                    } label: {
                        Text("测试连接")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text(llmTestStatus)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.5))
                        .lineLimit(1)
                }
                Text("配置 Key 后纪要/问答/长文优先用云端大模型；未配置时用端侧 Apple Intelligence 或本地算法。Key 仅存本机钥匙串。")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.text(0.35))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .id("sec.llm")

        // 自定义AI模板
        settingsSection("自定义AI模板") {
            VStack(spacing: 8) {
                ForEach(customTemplates.items) { ct in
                    HStack {
                        Text(ct.name).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text(0.8))
                        Spacer()
                        Button { customTemplates.remove(ct.id) } label: {
                            Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(.red.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .a11y("删除模板\(ct.name)")
                    }
                }
                TextField("模板名（如：周报）", text: $tplName)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                TextField("Prompt 指令", text: $tplInstruction)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                Button {
                    customTemplates.add(name: tplName, instruction: tplInstruction)
                    tplName = ""; tplInstruction = ""
                } label: {
                    Text("添加模板").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text())
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(theme.accent.opacity(0.7), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .id("sec.customai")
        }
        .onAppear { XFYunASR.shared.loadStoredCredentials() }
    }

    // MARK: - 同步与集成
    @ViewBuilder private var syncSections: some View {
        // WebDAV
        settingsSection("WebDAV 网盘") {
            VStack(spacing: 8) {
                TextField("服务器地址 https://…", text: $webdav.serverURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text())
                    .padding(8)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                TextField("用户名", text: $webdav.username)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text())
                    .padding(8)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                SecureField("密码 / 应用授权码", text: $webdavPassword)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text())
                    .padding(8)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .onChange(of: webdavPassword) { _, v in webdav.password = v }
                HStack {
                    Button {
                        Task {
                            let ok = await webdav.testConnection()
                            webdav.statusText = ok ? String(localized: "连接成功") : String(localized: "连接失败")
                        }
                    } label: {
                        Text("测试连接")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        Task { await webdav.uploadAll(store: store) }
                    } label: {
                        Text(webdav.isSyncing ? "上传中…" : "上传全部录音")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.text())
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(theme.accent.opacity(0.7), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(webdav.isSyncing)
                }
                if !webdav.statusText.isEmpty {
                    Text(webdav.statusText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.5))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .id("sec.webdav")

        // 飞书应用（云文档 / 妙记）
        settingsSection("飞书应用") {
            VStack(spacing: 8) {
                TextField("App ID（cli_ 开头）", text: $feishuAPI.appID)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                SecureField("App Secret", text: $feishuAPI.appSecret)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 8) {
                    Button {
                        Task { await feishuAPI.testConnection() }
                    } label: {
                        Text(feishuAPI.isTesting ? "连接中…" : "测试连接")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.text())
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(theme.accent.opacity(0.7), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(feishuAPI.isTesting)
                    if !feishuAPI.statusText.isEmpty {
                        Text(feishuAPI.statusText)
                            .font(.system(size: 11))
                            .foregroundStyle(feishuAPI.statusText == String(localized: "连接成功") ? .green : Theme.text(0.5))
                            .lineLimit(2)
                    }
                    Spacer()
                }
                Text("在飞书开放平台 › 自建应用 › 凭证与基础信息获取。需要权限：docx:document、drive:drive.metadata:readonly、minutes:minutes.basic:read、minutes:minutes.media:export、minutes:minutes.transcript:export。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text(0.35))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .id("sec.feishu")

        // 集成与报告
        settingsSection("集成与报告") {
            VStack(spacing: 8) {
                SecureField("Notion Token", text: $integrations.notionToken)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                TextField("Notion 页面 ID", text: $integrations.notionPage)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                TextField("飞书机器人 Webhook", text: $integrations.feishuWebhook)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Toggle("每周报告推送", isOn: $digestEnabled)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.8))
                        .tint(theme.accent)
                        .onChange(of: digestEnabled) { _, v in
                            Task {
                                if v {
                                    await DigestNotifier.scheduleWeekly(store: store)
                                } else {
                                    // 关闭必须取消已调度通知，否则会永久每周推送
                                    await DigestNotifier.cancelWeekly()
                                }
                            }
                        }
                    Spacer()
                    Button {
                        Task { await DigestNotifier.sendTest(store: store) }
                    } label: {
                        Text("测试报告").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .id("sec.integrations")

        // 同步加密
        settingsSection("同步加密") {
            VStack(spacing: 8) {
                Toggle("上传前端到端加密", isOn: Binding(get: { CryptoBox.enabled }, set: { CryptoBox.enabled = $0 }))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text(0.8)).tint(theme.accent)
                SecureField("加密口令", text: Binding(get: { CryptoBox.passphrase }, set: { CryptoBox.passphrase = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text())
                    .padding(8).background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                Button {
                    Task { await WebDAVSync.shared.pullAll(store: store) }
                } label: {
                    Text("从 WebDAV 拉取并解密").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
                Text("口令仅存本机钥匙串，云端只见密文。")
                    .font(.system(size: 11)).foregroundStyle(Theme.text(0.35))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .id("sec.encryption")
    }

    // MARK: - 组件
    private func settingsSection(_ title: String,
                                 @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.42))
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            content()
        }
        .glass(radius: 16)
    }

    // MARK: - 关键词自动打点

    /// 标记分组管理：新增 / 重命名 / 换色 / 删除
    private var markerGroupEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("标记可以归入分组，播放器里按分组着色并可筛选。分组在本机全局共享。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.35))

            ForEach(groupStore.groups) { g in
                HStack(spacing: 9) {
                    // 颜色点（点击换色）
                    Menu {
                        ForEach(Array(MarkerPalette.names.enumerated()), id: \.offset) { idx, name in
                            Button {
                                groupStore.setColor(idx, for: g)
                            } label: {
                                Label(name, systemImage: g.colorIndex == idx ? "checkmark" : "circle.fill")
                            }
                        }
                    } label: {
                        Circle()
                            .fill(MarkerPalette.color(at: g.colorIndex))
                            .frame(width: 18, height: 18)
                            .overlay {
                                Circle().strokeBorder(Theme.hairline, lineWidth: 1)
                            }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(String(localized: "修改分组颜色"))

                    // 分组名（点击重命名）
                    Button {
                        editingGroup = g
                        groupNameDraft = g.name
                    } label: {
                        Text(g.name)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    // 使用次数
                    let count = markerUsageCount(g.name)
                    Text(String(localized: "\(count) 个标记"))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.text(0.35))

                    // 删除
                    Button {
                        groupToDelete = g
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.4))
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "删除分组"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.surface(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // 新增分组
            HStack(spacing: 8) {
                TextField(String(localized: "新分组名称"), text: $newGroupName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text())
                    .padding(8)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .onSubmit { addGroup() }
                Button { addGroup() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(theme.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(newGroupName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .alert(String(localized: "重命名分组"), isPresented: Binding(
            get: { editingGroup != nil },
            set: { if !$0 { editingGroup = nil } }
        )) {
            TextField(String(localized: "分组名称"), text: $groupNameDraft)
            Button(String(localized: "取消"), role: .cancel) { editingGroup = nil }
            Button(String(localized: "保存")) {
                if let g = editingGroup {
                    groupStore.rename(g, to: groupNameDraft)
                }
                editingGroup = nil
            }
        }
        .alert(String(localized: "删除分组？"), isPresented: Binding(
            get: { groupToDelete != nil },
            set: { if !$0 { groupToDelete = nil } }
        )) {
            Button(String(localized: "取消"), role: .cancel) { groupToDelete = nil }
            Button(String(localized: "删除"), role: .destructive) {
                if let g = groupToDelete {
                    groupStore.remove(g)
                    // 已归入该分组的标记退回「未分组」
                    for rec in store.recordings {
                        store.renameMarkerGroup(from: g.name, to: "", for: rec)
                    }
                }
                groupToDelete = nil
            }
        } message: {
            Text(String(localized: "该分组下的标记会退回「未分组」，标记本身不会被删除。"))
        }
    }

    /// 某分组下的标记数量
    private func markerUsageCount(_ name: String) -> Int {
        store.recordings.reduce(0) { total, rec in
            total + rec.markers.filter { $0.group == name }.count
        }
    }

    private func addGroup() {
        let name = newGroupName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let used = Set(groupStore.groups.map(\.colorIndex))
        let nextColor = (0..<MarkerPalette.names.count).first { !used.contains($0) } ?? 0
        groupStore.add(name: name, colorIndex: nextColor)
        newGroupName = ""
    }

    private var keywordMarkerEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("录音时说出这些词，会自动在当前时刻打标记，方便事后回听定位。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text(0.38))
                .padding(.horizontal, 14)

            // 已有关键词
            if !markerKeywords.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(markerKeywords, id: \.self) { kw in
                        HStack(spacing: 4) {
                            Text(kw)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.text(0.75))
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    markerKeywords.removeAll { $0 == kw }
                                    KeywordMarkerPrefs.keywords = markerKeywords
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.surface(0.35))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.surface(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                    }
                }
                .padding(.horizontal, 14)

                HStack {
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            markerKeywords = []
                            KeywordMarkerPrefs.keywords = []
                        }
                    } label: {
                        Text("清空关键词")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.text(0.38))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
            }

            // 添加
            HStack(spacing: 8) {
                TextField("添加关键词，如「重点」", text: $keywordInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Theme.surface(0.05), in: Capsule())
                    .onSubmit { addKeyword() }
                Button { addKeyword() } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(keywordInput.trimmingCharacters(in: .whitespaces).isEmpty
                                         ? Theme.surface(0.3) : theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(keywordInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 14)

            // 冷却时间
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("重复冷却")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text(0.65))
                    Spacer()
                    Text("\(Int(markerCooldown)) 秒")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.text(0.45))
                }
                Slider(value: $markerCooldown, in: 2...60, step: 1) { editing in
                    if !editing { KeywordMarkerPrefs.cooldown = markerCooldown }
                }
                .tint(theme.accent)
                Text("同一关键词在该时间内不会重复打点")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.32))
            }
            .padding(.horizontal, 14)

            // 快捷预设：只列还没加的词；都加完了整行收起
            let recommended = ["重点", "决定", "风险", "待办"].filter { !markerKeywords.contains($0) }
            if !recommended.isEmpty {
                HStack(spacing: 6) {
                    Text("推荐")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.text(0.35))
                    ForEach(recommended, id: \.self) { kw in
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                markerKeywords.append(kw)
                                KeywordMarkerPrefs.keywords = markerKeywords
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus")
                                    .font(.system(size: 8, weight: .semibold))
                                Text(kw)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(Theme.text(0.55))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Theme.surface(0.06), in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
        }
    }

    private func addKeyword() {
        let kw = keywordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            if !markerKeywords.contains(kw) { markerKeywords.append(kw) }
            KeywordMarkerPrefs.keywords = markerKeywords
        }
        keywordInput = ""
    }

    /// 添加热词（支持逗号一次加多个）
    private func addHotword() {
        let text = hotwordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var added = false
        if text.contains(",") || text.contains("，") || text.contains("、") {
            added = hotwords.addBulk(text) > 0
        } else {
            added = hotwords.add(text)
        }
        if added {
            withAnimation(.easeOut(duration: 0.15)) { hotwordInput = "" }
        }
    }

    private func appearanceButton(_ title: String, icon: String, mode: Theme.AppearanceMode) -> some View {
        let selected = theme.appearanceMode == mode
        return Button {
            theme.setAppearance(mode)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(LocalizedStringKey(title))
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? Theme.text() : Theme.text(0.55))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(selected ? theme.accent.opacity(0.20) : Theme.surface(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(selected ? theme.accent.opacity(0.55) : Theme.surface(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)外观")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
    }

    private func settingsRow(_ title: String, icon: String,
                             @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text(0.4))
                .frame(width: 20)
            Text(LocalizedStringKey(title))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text(0.85))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// AI 可用状态徽章
private struct AIStatusBadge: View {
    @StateObject private var ai = AIEngine()

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ai.isAvailable ? Color.green : Color.orange)
                .frame(width: 6, height: 6)
            Text(ai.isAvailable ? "可用" : "降级模式")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ai.isAvailable ? .green.opacity(0.8) : .orange.opacity(0.8))
        }
    }
}