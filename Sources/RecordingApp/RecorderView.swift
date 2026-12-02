import SwiftUI
import AVFoundation
import Combine

/// 主录音界面（液态玻璃风）
struct RecorderView: View {
    @EnvironmentObject var recorder: AudioRecorder
    @ObservedObject private var theme = Theme.shared
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var systemAudio: SystemAudioRecorder
    @StateObject private var liveTranscriber = LiveTranscriber()
    @StateObject private var voiceCommander = VoiceCommander()
    @StateObject private var keywordWatcher = KeywordMarkerWatcher()
    @StateObject private var liveNotes = LiveNotesCollector()
    @ObservedObject private var sceneStore = ScenePresetStore.shared
    @State private var showLiveCaptions = false
    @State private var showTeleprompter = false
    @State private var showLiveSummary = false
    @State private var showTimerPanel = false
    /// 场景预设管理
    @State private var showSceneManager = false
    @State private var countdownRemaining = 0
    @State private var cancellables = Set<AnyCancellable>()
    /// 最近命中的关键词（用于录音时提示）
    @State private var lastKeywordHit: String? = nil
    /// 最近一次语音结构化指令（用于录音时提示）
    @State private var lastVoiceCommand: String? = nil
    /// 当前生效的场景预设 id（用于场景条高亮）
    @State private var activeSceneID: String?

    @StateObject private var toastCenter = RecorderToastCenter()

    var body: some View {
        ZStack {
            #if os(macOS)
            macContent
                .modifier(RecorderToastModifier(center: toastCenter, recorder: recorder))
            #else
            // 趣味：录音时星空粒子随音量起舞
            if recorder.isRecording && !recorder.isPaused {
                ParticleFieldView(level: recorder.meter.level)
                    .transition(.opacity)
            }

            VStack(spacing: 0) {
                #if os(iOS)
                if !recorder.isRecording {
                    header
                }
                #else
                header
                #endif

                if systemAudio.isRecording {
                    systemAudioBanner
                        .padding(.horizontal, 24)
                        .padding(.top, 10)
                }

                if recorder.isRecording {
                    RecordingStatusCard()
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer(minLength: 12)

                // 玻璃面板：波形 + 电平
                VStack(spacing: 12) {
                    WaveformView(meter: recorder.meter,
                                 active: recorder.isRecording && !recorder.isPaused,
                                 duration: recorder.durationSeconds,
                                 markers: recorder.markerItems)
                    LevelMeterView(meter: recorder.meter, isRecording: recorder.isRecording)
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 22)
                .glass(radius: 26)
                .padding(.horizontal, 24)

                Spacer(minLength: 14)

                // 实时字幕卡片（录音时显示；提词镜模式下由全屏层代替）
                if recorder.isRecording && showLiveCaptions && !showTeleprompter {
                    LiveCaptionCard(liveTranscriber: liveTranscriber)
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // 会议实时纪要（录音时滚动生成）
                if recorder.isRecording && showLiveSummary {
                    LiveSummaryPanel(text: liveTranscriber.finalText)
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // 语音收集的要点/待办/结论（录音时实时累积）
                if recorder.isRecording, !liveNotes.notes.isEmpty {
                    LiveNotesPanel(collector: liveNotes)
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // 定时录音状态栏（录音时显示自动停止/分段倒计时）
                if recorder.isRecording && (recorder.autoStopAfter != nil || recorder.segmentEvery != nil || recorder.segmentBySilence) {
                    TimerStatusBar()
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // 关键词命中提示（录音时自动打点）
                if recorder.isRecording, let hit = lastKeywordHit {
                    KeywordHitBanner(keyword: hit)
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .id(hit + String(Int(recorder.durationSeconds)))
                        .onAppear {
                            // 2.5 秒后自动淡出
                            Task {
                                try? await Task.sleep(nanoseconds: 2_500_000_000)
                                if lastKeywordHit == hit {
                                    withAnimation(.easeOut(duration: 0.3)) { lastKeywordHit = nil }
                                }
                            }
                        }
                }

                RecordButton(showLiveCaptions: $showLiveCaptions, liveTranscriber: liveTranscriber,
                                      liveNotes: liveNotes)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        LiveCaptionToggle(showLiveCaptions: $showLiveCaptions, liveTranscriber: liveTranscriber)
                        TimerPanelButton(showTimerPanel: $showTimerPanel)
                        Button {
                            recorder.enableAGC.toggle()
                        } label: {
                            recorderPillLabel(icon: "waveform", title: "AGC",
                                              selected: recorder.enableAGC)
                        }
                        .buttonStyle(.plain)
                        .help("实时自动增益：稳音量")
                        Button {
                            if voiceCommander.listening {
                                voiceCommander.stop()
                            } else {
                                voiceCommander.start()
                            }
                        } label: {
                            recorderPillLabel(icon: "mic", title: "语音",
                                              selected: voiceCommander.listening)
                        }
                        .buttonStyle(.plain)
                        .help("语音命令：说开始/停止录音")
                        Button {
                            showLiveSummary.toggle()
                        } label: {
                            recorderPillLabel(icon: "note.text", title: "纪要",
                                              selected: showLiveSummary)
                        }
                        .buttonStyle(.plain)
                        .help("会议实时纪要")
                        Button {
                            showTeleprompter.toggle()
                            if showTeleprompter {
                                showLiveCaptions = true
                                // 录音中立刻启动字幕引擎，保证提词镜有内容
                                if recorder.isRecording && !liveTranscriber.isActive {
                                    Task {
                                        _ = await liveTranscriber.requestPermission()
                                        await liveTranscriber.start()
                                        recorder.liveTranscriber = liveTranscriber
                                    }
                                }
                            }
                        } label: {
                            recorderPillLabel(icon: "text.book.closed", title: "提词",
                                              selected: showTeleprompter)
                        }
                        .buttonStyle(.plain)
                        .help("全屏大字提词镜")
                    }
                    .padding(.horizontal, 24)
                }

                Spacer(minLength: 20)
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: recorder.isRecording)
            #endif
        }
        // 倒计时递减
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if countdownRemaining > 0 {
                countdownRemaining -= 1
                if countdownRemaining == 0 {
                    startRecordingFromCountdown()
                }
            }
        }
        // 提词镜内的关闭按钮
        .onReceive(NotificationCenter.default.publisher(for: .closeTeleprompter)) { _ in
            showTeleprompter = false
        }
        .sheet(isPresented: $showSceneManager) {
            ScenePresetManagerView()
        }
        // 提词镜：全屏覆盖
        .overlay {
            if recorder.isRecording && showTeleprompter {
                TeleprompterView(liveTranscriber: liveTranscriber)
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .modifier(RecorderToastModifier(center: toastCenter, recorder: recorder))
        .overlay(alignment: .center) {
            if showTimerPanel {
                TimerPanel(showPanel: $showTimerPanel) { sec in
                    countdownRemaining = sec
                }
                .transition(.opacity)
            }
        }
        // 倒计时大数字显示
        .overlay(alignment: .center) {
            if countdownRemaining > 0 {
                VStack(spacing: 12) {
                    Text("\(countdownRemaining)")
                        .font(.system(size: 116, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.shadeBright)
                    Text("秒后开始录音")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.text(0.6))
                }
                .glass(radius: 24)
                .padding(.horizontal, 40)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .onAppear {
            // 开发预览：--demo-clipping 伪造削波状态，便于检查输入提示
            if CommandLine.arguments.contains("--demo-clipping") {
                recorder.activeDeviceName = "MacBook Pro 麦克风"
                recorder.isClipping = true
                recorder.meter.level = 0.92
                recorder.meter.peak = 0.99
            }
            // 开发预览：--demo-live 伪造实时字幕内容，便于检查右栏排版
            if CommandLine.arguments.contains("--demo-live") {
                liveTranscriber.finalText = """
                大家好，我是张伟，负责这块。
                今天我们讨论三个方向。
                第一是方言识别，要覆盖黄山话，词库还得补。
                第二是转写准确率，电流声要彻底解决。
                """
                liveTranscriber.partialText = "第三是本地优先，录音不能上云"
                showLiveCaptions = true
            }
            // 开发预览模式（--demo-*）不请求麦克风权限，避免弹窗遮挡
            if !DemoData.isDemo {
                Task { await recorder.requestPermission() }
                Task { await liveTranscriber.requestPermission() }
            }

            // 自动分段回调：停止→保存→重启
            recorder.onAutoSegment = {
                Task {
                    let markers = recorder.markerItems
                    let url = await recorder.stop()
                    if let url {
                        let saved = store.save(url: url, markers: markers)
                        if SaveOutcome.countsAsSegment(saved: saved) {
                            recorder.segmentsSaved += 1
                        } else {
                            recorder.errorMessage = SaveOutcome.feedback(saved: saved,
                                                                         errorMessage: store.saveErrorMessage)
                                .errorText
                        }
                        // 重启录音
                        let devices = AudioRecorder.discoverDevices()
                        guard let device = devices.first(where: { $0.uniqueID == recorder.selectedDeviceUID })
                                ?? devices.first
                                ?? AVCaptureDevice.default(for: .audio) else { return }
                        let newUrl = makeRecordingURL()
                        try? await recorder.start(device: device, to: newUrl, continuing: true)
                    }
                }
            }

            // 自动停止回调：停止→保存→清理
            recorder.onAutoStop = {
                Task {
                    let markers = recorder.markerItems
                    let url = await recorder.stop()
                    if let url {
                        if !store.save(url: url, markers: markers) {
                            recorder.errorMessage = store.saveErrorMessage
                        }
                    }
                    recorder.autoStopAfter = nil
                    recorder.segmentEvery = nil
                    recorder.segmentBySilence = false
                    recorder.willStopAt = nil
                }
            }
        }
        .onChange(of: recorder.isRecording) { _, isRecording in
            if isRecording {
                keywordWatcher.reload()
                keywordWatcher.reset()
                liveNotes.clear()
            } else {
                keywordWatcher.reset()
            }
        }
        // 语音结构化指令：打标记 / 收集要点 / 待办 / 结论
        .onReceive(NotificationCenter.default.publisher(for: .voiceStructureCommand)) { note in
            guard recorder.isRecording, let cmd = note.object as? VoiceCommand else { return }
            switch cmd {
            case .marker:
                recorder.addMarkerNow()
                Haptics.impact()
                lastVoiceCommand = String(localized: "已打标记")
            case .keyPoint(let text):
                liveNotes.add(kind: .keyPoint, text: text, time: recorder.durationSeconds)
                Haptics.impact()
                lastVoiceCommand = String(localized: "要点：\(text)")
            case .actionItem(let text):
                liveNotes.add(kind: .actionItem, text: text, time: recorder.durationSeconds)
                Haptics.impact()
                lastVoiceCommand = String(localized: "待办：\(text)")
            case .decision(let text):
                liveNotes.add(kind: .decision, text: text, time: recorder.durationSeconds)
                Haptics.impact()
                lastVoiceCommand = String(localized: "结论：\(text)")
            }
        }
        // 关键词自动打点：实时转写出现关键词时，在当前时刻打标记
        .onChange(of: liveTranscriber.finalText) { _, newText in
            guard recorder.isRecording else { return }
            keywordWatcher.check(finalText: newText,
                                 partialText: liveTranscriber.partialText,
                                 now: recorder.durationSeconds) { keyword in
                recorder.addMarkerNow()
                Haptics.impact()
                lastKeywordHit = keyword
            }
        }
        .onChange(of: liveTranscriber.partialText) { _, newText in
            guard recorder.isRecording else { return }
            keywordWatcher.check(finalText: liveTranscriber.finalText,
                                 partialText: newText,
                                 now: recorder.durationSeconds) { keyword in
                recorder.addMarkerNow()
                Haptics.impact()
                lastKeywordHit = keyword
            }
        }
    }

    #if os(macOS)
    // MARK: - Mac 工作区

    private var macContent: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                macHeader
                Divider().overlay(Theme.cardBorder)

                VStack(spacing: 0) {
                    macSceneStrip
                    GeometryReader { geo in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if systemAudio.isRecording {
                                systemAudioBanner
                            }

                            macRecorderPanel

                            // 实时字幕已在右栏显示，左栏不重复
                            if recorder.isRecording && showLiveSummary {
                                LiveSummaryPanel(text: liveTranscriber.finalText)
                            }
                            if recorder.isRecording, !liveNotes.notes.isEmpty {
                                LiveNotesPanel(collector: liveNotes)
                            }
                            if recorder.isRecording
                                && (recorder.autoStopAfter != nil || recorder.segmentEvery != nil || recorder.segmentBySilence) {
                                TimerStatusBar()
                            }
                            if recorder.isRecording, let hit = lastKeywordHit {
                                KeywordHitBanner(keyword: hit)
                                    .id(hit + String(Int(recorder.durationSeconds)))
                                    .onAppear {
                                        Task {
                                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                                            if lastKeywordHit == hit {
                                                withAnimation(.easeOut(duration: 0.3)) { lastKeywordHit = nil }
                                            }
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                        .padding(.bottom, 8)
                        .frame(minHeight: geo.size.height, alignment: .top)
                    }
                    }
                    .frame(maxHeight: .infinity)

                    Divider().overlay(Theme.cardBorder)
                    macPillRow
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                        .background(Theme.surface(0.02))
                }
                .frame(maxHeight: .infinity)
            }

            Divider().overlay(Theme.cardBorder)

            if recorder.isRecording && showLiveCaptions {
                // 录音中：右栏换成实时转写，录完自动回到检查器
                MacLiveTranscriptSidebar(liveTranscriber: liveTranscriber,
                                         lastKeywordHit: lastKeywordHit)
            } else {
                MacRecorderInspector()
                    .frame(width: 270)
                    .background(Theme.surface(0.02))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var macHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("录音")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.text())
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 5, height: 5)
                    Text(LocalizedStringKey(statusText))
                        .font(.system(size: 11))
                        .foregroundStyle(statusColor)
                    if store.streak > 0 {
                        Text("\(store.streak) 天连续")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.35))
                    }
                }
            }
            Spacer(minLength: 12)
            sceneMenu
            DeviceSelector()
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    /// Mac 场景条：一排可直接点的预设，比菜单快
    private var macSceneStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("场景")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.text(0.32))
                    .padding(.trailing, 2)

                ForEach(sceneStore.presets) { preset in
                    let on = activeSceneID == preset.id
                    Button {
                        applyScene(preset)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: preset.icon)
                                .font(.system(size: 9, weight: .medium))
                            Text(preset.name)
                                .font(.system(size: 10, weight: activeSceneID == preset.id ? .semibold : .regular))
                        }
                        .foregroundStyle(on ? theme.accent : Theme.text(0.6))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(on ? theme.accent.opacity(0.12) : Theme.surface(0.05))
                        )
                        .overlay(
                            Capsule().strokeBorder(on ? theme.accent.opacity(0.3) : Theme.hairline,
                                                   lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(preset.name)
                }

                Button {
                    showSceneManager = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Theme.text(0.4))
                        .frame(width: 22, height: 22)
                        .background(Theme.surface(0.05), in: Circle())
                        .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("管理场景预设")
            }
            .padding(.horizontal, 24)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
    }

    private var macRecorderPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(formatDuration(recorder.durationSeconds))
                        .font(.system(size: 52, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text())
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.15), value: Int(recorder.durationSeconds))

                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 5, height: 5)
                        Text(LocalizedStringKey(statusText))
                            .font(.system(size: 10))
                            .foregroundStyle(statusColor)
                        if !recorder.markerItems.isEmpty {
                            Text("· \(recorder.markerItems.count) 标记")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.text(0.4))
                        }
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 8) {
                    if recorder.isRecording {
                        macSmallButton(icon: recorder.isPaused ? "play.fill" : "pause.fill") {
                            if recorder.isPaused { recorder.resume() } else { recorder.pause() }
                        }
                        macSmallButton(icon: "bookmark.fill") {
                            recorder.addMarkerNow()
                        }
                        if !recorder.markerItems.isEmpty {
                            macSmallButton(icon: "arrow.uturn.backward") {
                                recorder.undoLastMarker()
                            }
                            .help("撤销最近一个标记")
                        }
                    }
                    macRecordButton
                }
            }

            WaveformView(meter: recorder.meter,
                         active: recorder.isRecording && !recorder.isPaused,
                         duration: recorder.durationSeconds,
                         markers: recorder.markerItems)
                .frame(minHeight: 190, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    // 没有输入电平时给出说明，放在波形上方避免压住波形
                    if recorder.meter.waveform.allSatisfy({ $0 == 0 }) {
                        Text(recorder.isRecording
                             ? LocalizedStringKey("正在等待输入信号…")
                             : LocalizedStringKey("点按开始录音，波形会实时出现"))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.text(0.3))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Theme.pageBackground.opacity(0.92), in: Capsule())
                            .padding(.top, 6)
                            .allowsHitTesting(false)
                    }
                }

            LevelMeterView(meter: recorder.meter, isRecording: recorder.isRecording)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "mic")
                        .font(.system(size: 9, weight: .medium))
                    Text(recorder.activeDeviceName.isEmpty
                         ? String(localized: "未选择输入设备")
                         : recorder.activeDeviceName)
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(Theme.text(0.4))

                if recorder.isClipping {
                    ClippingBadge()
                        .transition(.opacity)
                }

                Spacer(minLength: 8)
                Text("⌥⌘R 开始 / 停止 · ⌘M 标记")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Theme.text(0.28))
            }

            if let err = recorder.errorMessage {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
        .padding(22)
        .frame(maxHeight: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
    }

    private var macRecordButton: some View {
        Button {
            if recorder.isRecording {
                Task { await macFinish() }
            } else {
                macStart()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(recorder.isRecording ? Color.red : theme.accent)
                    .frame(width: 62, height: 62)
                Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(recorder.isRecording
              ? String(localized: "完成并保存")
              : String(localized: "开始录音"))
    }

    private func macSmallButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.text(0.6))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.surface(0.06)))
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// Mac：字幕开关（语言放进右键菜单，避免处理栏换行）
    private var macCaptionPill: some View {
        Button {
            showLiveCaptions.toggle()
        } label: {
            recorderPillLabel(icon: showLiveCaptions ? "captions.bubble.fill" : "captions.bubble",
                              title: "字幕",
                              selected: showLiveCaptions)
        }
        .buttonStyle(.plain)
        .help("实时字幕 · 右键切换语言")
        .contextMenu {
            ForEach(LiveTranscriber.Language.allCases) { lang in
                Button {
                    liveTranscriber.selectedLanguage = lang
                } label: {
                    if liveTranscriber.selectedLanguage == lang {
                        Label(lang.displayName, systemImage: "checkmark")
                    } else {
                        Text(lang.displayName)
                    }
                }
            }
        }
    }

    private var macPillRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("处理")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.text(0.35))

            HStack(spacing: 8) {
                #if os(macOS)
                macCaptionPill
                #else
                LiveCaptionToggle(showLiveCaptions: $showLiveCaptions,
                                  liveTranscriber: liveTranscriber)
                #endif
                TimerPanelButton(showTimerPanel: $showTimerPanel)

                Button {
                    recorder.enableAGC.toggle()
                } label: {
                    recorderPillLabel(icon: "waveform", title: "AGC",
                                      selected: recorder.enableAGC)
                }
                .buttonStyle(.plain)
                .help("实时自动增益：稳音量")

                Button {
                    if voiceCommander.listening {
                        voiceCommander.stop()
                    } else {
                        voiceCommander.start()
                    }
                } label: {
                    recorderPillLabel(icon: "mic", title: "语音",
                                      selected: voiceCommander.listening)
                }
                .buttonStyle(.plain)
                .help("语音命令：说开始/停止录音")

                Button {
                    showLiveSummary.toggle()
                } label: {
                    recorderPillLabel(icon: "note.text", title: "纪要",
                                      selected: showLiveSummary)
                }
                .buttonStyle(.plain)
                .help("会议实时纪要")

                Button {
                    showTeleprompter.toggle()
                    if showTeleprompter {
                        showLiveCaptions = true
                        if recorder.isRecording && !liveTranscriber.isActive {
                            Task {
                                _ = await liveTranscriber.requestPermission()
                                await liveTranscriber.start()
                                recorder.liveTranscriber = liveTranscriber
                            }
                        }
                    }
                } label: {
                    recorderPillLabel(icon: "text.book.closed", title: "提词",
                                      selected: showTeleprompter)
                }
                .buttonStyle(.plain)
                .help("全屏大字提词镜")

                Spacer(minLength: 0)
            }
        }
    }

    private func macStart() {
        let devices = AudioRecorder.discoverDevices()
        guard let device = devices.first(where: { $0.uniqueID == recorder.selectedDeviceUID })
                ?? devices.first
                ?? AVCaptureDevice.default(for: .audio) else {
            recorder.errorMessage = String(localized: "没有可用的录音设备")
            return
        }
        Task {
            let url = makeRecordingURL()
            if showLiveCaptions {
                await liveTranscriber.start()
                recorder.liveTranscriber = liveTranscriber
            }
            do {
                try await recorder.start(device: device, to: url)
            } catch {
                recorder.errorMessage = error.localizedDescription
            }
        }
    }

    /// 打标记并入撤销栈（主线程执行，UndoStack 是 MainActor）
    private func addMarkerWithUndo() {
        recorder.addMarkerNow()
        if let last = recorder.markerItems.last {
            let t = last.time
            UndoStack.shared.push(title: String(localized: "标记 @\(formatDuration(t))")) { [weak recorder] in
                recorder?.removeMarker(at: t)
            }
        }
    }

    private func macFinish() async {
        let markers = recorder.markerItems
        let url = await recorder.stop()

        var finalText: String? = nil
        var finalSegments: [TranscriptSegment] = []
        if showLiveCaptions {
            let (text, segments) = await liveTranscriber.stop()
            recorder.liveTranscriber = nil
            finalText = text.isEmpty ? nil : text
            finalSegments = segments
        }

        guard let url else { return }
        let saved = store.save(url: url, markers: markers, transcript: finalText, segments: finalSegments)
        if !saved {
            recorder.errorMessage = store.saveErrorMessage
            return
        }

        if !liveNotes.notes.isEmpty, let rec = store.recordings.first {
            let lines = liveNotes.notes.map { "[\($0.kind.rawValue)] \($0.text)" }
            let existing = rec.notes ?? ""
            let merged = existing.isEmpty ? lines.joined(separator: "\n")
                                         : existing + "\n" + lines.joined(separator: "\n")
            store.setNotes(rec, notes: merged)
        }
        liveNotes.clear()

        let autoSmart = UserDefaults.standard.bool(forKey: "settings.autoSmart")
        let autoTranscribe = UserDefaults.standard.bool(forKey: "settings.autoTranscribe")
        if (autoSmart || autoTranscribe), let rec = store.recordings.first {
            Task {
                if autoSmart {
                    await SmartPipeline.process(rec, store: store)
                } else if rec.transcript == nil {
                    if let out = try? await ASRRouter.transcribe(recording: rec) {
                        store.setTranscript(out.text, segments: out.segments, for: rec)
                    }
                }
            }
        }
    }
    #endif

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("AI录音")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text())
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(statusText))
                        .font(.system(size: 12))
                        .foregroundStyle(statusColor)
                    if store.streak > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "flame")
                                .font(.system(size: 9, weight: .medium))
                            Text("\(store.streak) 天连续")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Theme.text(0.45))
                    }
                }
            }
            Spacer(minLength: 12)
            sceneMenu
            DeviceSelector()
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
    }

    private var sceneMenu: some View {
        Menu {
            ForEach(ScenePresetStore.shared.presets) { preset in
                Button { applyScene(preset) } label: {
                    Label(preset.name, systemImage: preset.icon)
                }
            }
            Divider()
            Button { showSceneManager = true } label: {
                Label("管理场景预设…", systemImage: "slider.horizontal.3")
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.icon())
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Capsule().fill(Theme.surface(0.055)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("场景预设")
    }

    /// 应用场景预设：一次性切换录音时的各项开关
    private func applyScene(_ preset: ScenePreset) {
        activeSceneID = preset.id
        recorder.enableAGC = preset.enableAGC
        recorder.segmentEvery = preset.segmentEvery > 0 ? preset.segmentEvery : nil
        recorder.segmentBySilence = preset.segmentBySilence
        showLiveCaptions = preset.liveCaptions
        showLiveSummary = preset.liveSummary
        if preset.voiceCommands {
            if !voiceCommander.listening { voiceCommander.start() }
        } else {
            voiceCommander.stop()
        }
        // 关键词打点开关 = 关键词列表是否为空（watcher 依此判断）
        if preset.keywordWatching {
            if !preset.keywords.isEmpty { KeywordMarkerPrefs.keywords = preset.keywords }
        } else {
            KeywordMarkerPrefs.keywords = []
        }
        keywordWatcher.reload()
        if !preset.hotwords.isEmpty {
            HotwordStore.shared.words = preset.hotwords
        }
        Haptics.impact()
    }

    private var statusText: String {
        if recorder.isRecording { return recorder.isPaused ? "已暂停" : "正在录音" }
        return "准备就绪"
    }

    private var statusColor: Color {
        if recorder.isRecording { return recorder.isPaused ? .orange : .red }
        return Theme.surface(0.5)
    }

    private var systemAudioBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.shadeBright)
            VStack(alignment: .leading, spacing: 1) {
                Text("正在录制系统声音")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text(0.92))
                if let err = systemAudio.errorMessage {
                    // 写盘失败 / 流错误要立刻可见，避免录完才发现缺内容
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                } else {
                    Text(formatDuration(systemAudio.durationSeconds))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.text(0.55))
                }
            }
            Spacer()
            Button {
                Task {
                    let url = await systemAudio.stop()
                    if let url { store.save(url: url) }
                }
            } label: {
                Text("停止并保存")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.75), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glass(radius: 16)
    }

    private func startRecordingFromCountdown() {
        let devices = AudioRecorder.discoverDevices()
        guard let device = devices.first(where: { $0.uniqueID == recorder.selectedDeviceUID })
                ?? devices.first
                ?? AVCaptureDevice.default(for: .audio) else {
            recorder.errorMessage = String(localized: "没有可用的录音设备")
            return
        }
        Task {
            let url = makeRecordingURL()
            if showLiveCaptions {
                await liveTranscriber.start()
                recorder.liveTranscriber = liveTranscriber
            }
            do {
                try await recorder.start(device: device, to: url)
            } catch {
                recorder.errorMessage = error.localizedDescription
            }
        }
    }
}

/// 录制页底部开关统一样式：未选中中性、选中淡主题色，不再混用系统 Toggle 外观
private struct RecorderPillModifier: ViewModifier {
    @ObservedObject private var theme = Theme.shared
    let selected: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(selected ? theme.accent : Theme.text(0.6))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? theme.accent.opacity(0.13) : Theme.surface(0.05)))
            .overlay(
                Capsule().strokeBorder(selected ? theme.accent.opacity(0.32) : Theme.hairline,
                                       lineWidth: 1)
            )
    }
}

@ViewBuilder
private func recorderPillLabel(icon: String, title: LocalizedStringKey, selected: Bool) -> some View {
    HStack(spacing: 5) {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .semibold))
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
    .modifier(RecorderPillModifier(selected: selected))
}

/// 实时字幕开关 + 语言选择器
struct LiveCaptionToggle: View {
    @Binding var showLiveCaptions: Bool
    let liveTranscriber: LiveTranscriber
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        VStack(spacing: 8) {
            Button {
                showLiveCaptions.toggle()
            } label: {
                recorderPillLabel(icon: showLiveCaptions ? "captions.bubble.fill" : "captions.bubble",
                                  title: "字幕",
                                  selected: showLiveCaptions)
            }
            .buttonStyle(.plain)

            if showLiveCaptions {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(LiveTranscriber.Language.allCases) { lang in
                            let selected = liveTranscriber.selectedLanguage == lang
                            Button {
                                liveTranscriber.selectedLanguage = lang
                            } label: {
                                Text(lang.displayName)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(selected ? theme.accent : Theme.text(0.55))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(selected ? theme.accent.opacity(0.12) : Theme.surface(0.05)))
                                    .overlay(
                                        Capsule().strokeBorder(selected ? theme.accent.opacity(0.3) : Theme.hairline,
                                                               lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showLiveCaptions)
    }
}

/// 实时字幕悬浮卡片（玻璃 + 自动滚动）
struct LiveCaptionCard: View {
    let liveTranscriber: LiveTranscriber
    @State private var translateTarget: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "captions.bubble")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.shared.accent)
                Text("实时字幕")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.7))
                if liveTranscriber.isActive {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                }
                Spacer()
                Menu {
                    Button("关闭翻译") { translateTarget = nil }
                    Button("English") { translateTarget = "en" }
                    Button("日本語") { translateTarget = "ja" }
                    Button("한국어") { translateTarget = "ko" }
                } label: {
                    Image(systemName: translateTarget == nil ? "globe" : "character.bubble.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(translateTarget == nil ? Theme.surface(0.4) : .cyan)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if liveTranscriber.finalText.isEmpty && liveTranscriber.partialText.isEmpty {
                            Text("等待语音输入…")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text(0.3))
                                .id("empty")
                        } else {
                            Text(liveTranscriber.finalText)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.text(0.92))
                                .id("final")
                            if !liveTranscriber.partialText.isEmpty {
                                Text(liveTranscriber.partialText)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.text(0.4))
                                    .italic()
                                    .id("partial")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 110)
                .onChange(of: liveTranscriber.finalText) { _, _ in
                    proxy.scrollTo("partial", anchor: .bottom)
                }
                .onChange(of: liveTranscriber.partialText) { _, _ in
                    proxy.scrollTo("partial", anchor: .bottom)
                }
            }

            if let target = translateTarget {
                if #available(iOS 18.0, macOS 15.0, *) {
                    TranslatedCaption(source: liveTranscriber.finalText, targetCode: target)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glass(radius: 18)
    }
}

/// 录音状态卡片（液态玻璃）
struct RecordingStatusCard: View {
    @EnvironmentObject var recorder: AudioRecorder
    @ObservedObject private var theme = Theme.shared

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 1) {
                #if os(iOS)
                Text(formatDuration(recorder.durationSeconds))
                    .font(.system(size: 32, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.accent)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.15), value: recorder.durationSeconds)
                #else
                Text(formatDuration(recorder.durationSeconds))
                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text())
                #endif
                Text("时长")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.55))
            }
            Rectangle()
                .fill(Theme.surface(0.15))
                .frame(width: 1, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(recorder.activeDeviceName.isEmpty ? "默认设备" : recorder.activeDeviceName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text(0.92))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("输入设备")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.text(0.55))
            }
            Spacer(minLength: 0)

            if recorder.isRecording && !recorder.isPaused {
                HStack(spacing: 5) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    Text("REC")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glass(radius: 20)
    }
}

/// 录音控制按钮（液态玻璃 + 渐变核心）
struct RecordButton: View {
    @EnvironmentObject var recorder: AudioRecorder
    @EnvironmentObject var store: RecordingStore
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var groupStore = MarkerGroupStore.shared
    @Binding var showLiveCaptions: Bool
    let liveTranscriber: LiveTranscriber
    /// 语音收集的要点/待办/结论（录音结束写进备注）
    @ObservedObject var liveNotes: LiveNotesCollector

    @State private var showSaved = false

    var body: some View {
        VStack(spacing: 16) {
            Button {
                handleAction()
            } label: {
                ZStack {
                    // 录制中：单圈静态红环（不做呼吸/扩散动画）
                    if recorder.isRecording && !recorder.isPaused {
                        Circle()
                            .stroke(Color.red.opacity(0.35), lineWidth: 2)
                            .frame(width: 138, height: 138)
                    }

                    // 外环：发丝描边
                    Circle()
                        .strokeBorder(Theme.cardBorder, lineWidth: 1)
                        .frame(width: 124, height: 124)

                    // 核心：实心色块，无高光叠层
                    ZStack {
                        Circle()
                            .fill(recorder.isRecording
                                  ? (recorder.isPaused ? Color.orange : Color.red)
                                  : theme.accent)
                            .frame(width: 86, height: 86)

                        Image(systemName: icon)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(ScalePressStyle())
            .keyboardShortcut("r", modifiers: .command)
            .help("⌘R 开始/暂停录音")
            .accessibilityLabel(recorder.isRecording ? (recorder.isPaused ? "继续录音" : "暂停录音") : "开始录音")
            .accessibilityAddTraits(.isButton)

            if showSaved {
                Label("已保存到本地", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.green.opacity(0.9))
                    .transition(.opacity)
            }

            if recorder.isRecording {
                Button {
                    Task { await finishRecording() }
                } label: {
                    Label("完成并保存", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text())
                        .frame(maxWidth: 220)
                }
                .buttonStyle(GlassButtonStyle(radius: 22))
                .transition(.opacity.combined(with: .move(edge: .bottom)))

                HStack(spacing: 8) {
                    Button {
                        recorder.addMarkerNow()
                        if let last = recorder.markerItems.last {
                            let t = last.time
                            UndoStack.shared.push(title: String(localized: "标记 @\(formatDuration(t))")) { [weak recorder] in
                                recorder?.removeMarker(at: t)
                            }
                        }
                        Haptics.impact()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 11))
                            Text("打点 \(recorder.markers.count)")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Theme.text(0.85))
                    }
                    .buttonStyle(GlassButtonStyle(radius: 16, padding: 9))
                    .keyboardShortcut("m", modifiers: .command)
                    .help("⌘M 打一个标记")
                    .contextMenu {
                        // 长按选择分组打点
                        ForEach(groupStore.groups) { g in
                            Button {
                                recorder.addMarkerNow(group: g.name)
                                Haptics.impact()
                            } label: {
                                Label(g.name, systemImage: "bookmark.fill")
                            }
                        }
                    }

                    if recorder.isClipping {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                            Text("削波")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.4), lineWidth: 1))
                        .transition(.opacity)
                    }
                }
            }

            if let err = recorder.errorMessage {
                Text(err)
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }

            if let err = liveTranscriber.errorMessage {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                    .transition(.opacity)
            }
        }
        .onChange(of: recorder.isRecording) { _, _ in
            // 录音意外停止时清理字幕引擎
            if !recorder.isRecording && showLiveCaptions && liveTranscriber.isActive {
                Task {
                    _ = await liveTranscriber.stop()
                    recorder.liveTranscriber = nil
                }
            }
        }
    }

    private var icon: String {
        if recorder.isRecording && !recorder.isPaused { return "pause.fill" }
        if recorder.isRecording && recorder.isPaused { return "play.fill" }
        return "mic.fill"
    }

    private func handleAction() {
        Haptics.impact()
        if recorder.isRecording {
            if recorder.isPaused { recorder.resume() } else { recorder.pause() }
            return
        }

        let devices = AudioRecorder.discoverDevices()
        guard let device = devices.first(where: { $0.uniqueID == recorder.selectedDeviceUID })
                ?? devices.first
                ?? AVCaptureDevice.default(for: .audio) else {
            recorder.errorMessage = String(localized: "没有可用的录音设备")
            return
        }
        Task {
            let url = makeRecordingURL()

            // 先启动实时字幕引擎
            if showLiveCaptions {
                await liveTranscriber.start()
                recorder.liveTranscriber = liveTranscriber
            }

            do {
                try await recorder.start(device: device, to: url)
            } catch {
                recorder.errorMessage = error.localizedDescription
            }
        }
    }

    private func finishRecording() async {
        let markers = recorder.markerItems
        let url = await recorder.stop()

        var finalText: String? = nil
        var finalSegments: [TranscriptSegment] = []

        if showLiveCaptions {
            let (text, segments) = await liveTranscriber.stop()
            recorder.liveTranscriber = nil
            finalText = text.isEmpty ? nil : text
            finalSegments = segments
        }

        if let url {
            let saved = store.save(url: url, markers: markers, transcript: finalText, segments: finalSegments)
            switch SaveOutcome.feedback(saved: saved, errorMessage: store.saveErrorMessage) {
            case .saved:
                Haptics.success()
                withAnimation(.easeOut(duration: 0.2)) { showSaved = true }
            case .failed(let reason):
                // 保存失败（磁盘满 / 权限）：明确告知，避免误报「已保存」后丢录音
                Haptics.warning()
                recorder.errorMessage = reason
            }

            // 语音收集的要点/待办/结论：写进录音备注（不依赖 AI，录音时就说完了）
            if !liveNotes.notes.isEmpty, let rec = store.recordings.first {
                let lines = liveNotes.notes.map { "[\($0.kind.rawValue)] \($0.text)" }
                let existing = rec.notes ?? ""
                let merged = existing.isEmpty ? lines.joined(separator: "\n")
                                             : existing + "\n" + lines.joined(separator: "\n")
                store.setNotes(rec, notes: merged)
            }
            liveNotes.clear()

            // v3.0 录完自动处理：智能全流程 或 仅转写
            let autoSmart = UserDefaults.standard.bool(forKey: "settings.autoSmart")
            let autoTranscribe = UserDefaults.standard.bool(forKey: "settings.autoTranscribe")
            if autoSmart || autoTranscribe, let rec = store.recordings.first {
                Task {
                    if autoSmart {
                        await SmartPipeline.process(rec, store: store)
                    } else if rec.transcript == nil {
                        // 跟随「转写引擎」设置（默认讯飞方言），不再固定用 Apple 本地
                        if let out = try? await ASRRouter.transcribe(recording: rec) {
                            store.setTranscript(out.text, segments: out.segments, for: rec)
                        }
                    }
                }
            }

            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeIn(duration: 0.3)) { showSaved = false }
        }
    }
}

// MARK: - 定时录音面板按钮

struct TimerPanelButton: View {
    @Binding var showTimerPanel: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                showTimerPanel.toggle()
            }
        } label: {
            recorderPillLabel(icon: "timer", title: "定时", selected: showTimerPanel)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 定时录音状态栏（录音时显示）

struct TimerStatusBar: View {
    @EnvironmentObject var recorder: AudioRecorder

    var body: some View {
        HStack(spacing: 12) {
            // 自动停止倒计时
            if let stopAt = recorder.willStopAt {
                let remaining = stopAt.timeIntervalSinceNow
                if remaining > 0 {
                    VStack(alignment: .leading, spacing: 1) {
                        Image(systemName: "stop.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.red.opacity(0.8))
                        Text("自动停止 \(formatDuration(remaining))")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.red.opacity(0.9))
                    }
                    Divider().frame(height: 24).overlay(Theme.surface(0.1))
                }
            }

            // 自动分段倒计时
            if recorder.segmentEvery != nil || recorder.segmentBySilence {
                VStack(alignment: .leading, spacing: 1) {
                    Image(systemName: "scissors")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.shadeBase)
                    if recorder.segmentEvery != nil {
                        Text("分段 \(formatDuration(recorder.nextSegmentIn))")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.shadeDeep)
                    } else {
                        Text("静音分段")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.shadeDeep)
                    }
                }
                Divider().frame(height: 24).overlay(Theme.surface(0.1))
            }

            // 已分段数
            if recorder.segmentsSaved > 0 {
                VStack(alignment: .leading, spacing: 1) {
                    Image(systemName: "layer.stack")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.shadeBright)
                    Text("已分段 \(recorder.segmentsSaved)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.shadeDeep)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glass(radius: 14)
    }
}

// MARK: - 定时录音设置面板

struct TimerPanel: View {
    @EnvironmentObject var recorder: AudioRecorder
    @Binding var showPanel: Bool

    @State private var autoStopDuration = 0
    @State private var segmentInterval = 0
    @State private var segmentSilence = false
    @State private var silenceDuration = 2.0

    /// 倒计时开始回调
    var onCountdownStart: (Int) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 14) {
            // 倒计时开始
            VStack(alignment: .leading, spacing: 6) {
                Label("倒计时开始", systemImage: "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text(0.6))
                HStack(spacing: 4) {
                    ForEach([0, 5, 10, 30, 60], id: \.self) { sec in
                        Button {
                            onCountdownStart(sec)
                        } label: {
                            Text(sec == 0 ? "关" : "\(sec)秒")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.text(0.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Theme.surface(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(Theme.surface(0.08))

            // 自动停止时长
            VStack(alignment: .leading, spacing: 6) {
                Label("自动停止时长", systemImage: "stop.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text(0.6))
                HStack(spacing: 4) {
                    ForEach([0, 1, 5, 10, 30, 60], id: \.self) { min in
                        let sec = min * 60
                        Button {
                            autoStopDuration = sec
                            recorder.autoStopAfter = sec > 0 ? Double(sec) : nil
                            recorder.willStopAt = sec > 0 ? Date().addingTimeInterval(Double(sec)) : nil
                        } label: {
                            Text(min == 0 ? "关" : "\(min)分钟")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(autoStopDuration == sec ? .red : Theme.surface(0.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(autoStopDuration == sec ? Color.red.opacity(0.12) : Theme.surface(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(Theme.surface(0.08))

            // 自动分段
            VStack(alignment: .leading, spacing: 6) {
                Label("自动分段", systemImage: "scissors")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text(0.6))
                HStack(spacing: 4) {
                    ForEach([0, 5, 10, 20, 30, 60], id: \.self) { min in
                        let sec = min * 60
                        Button {
                            segmentInterval = sec
                            recorder.segmentEvery = sec > 0 ? Double(sec) : nil
                        } label: {
                            Text(min == 0 ? "关" : "\(min)分钟")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(segmentInterval == sec ? .cyan : Theme.surface(0.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(segmentInterval == sec ? Color.cyan.opacity(0.12) : Theme.surface(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 静音分段
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label("静音自动分段", systemImage: "waveform.equation")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text(0.6))
                    Spacer()
                    Button {
                        segmentSilence.toggle()
                        recorder.segmentBySilence = segmentSilence
                    } label: {
                        Circle()
                            .fill(segmentSilence ? Color.cyan : Theme.surface(0.15))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(segmentSilence ? Color.cyan : Theme.hairline, lineWidth: 1))
                            .overlay(
                                Image(systemName: segmentSilence ? "checkmark" : "")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Theme.text())
                            )
                    }
                    .buttonStyle(.plain)
                }

                if segmentSilence {
                    HStack(spacing: 8) {
                        Text("静音超过")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.45))
                        Slider(value: $silenceDuration, in: 0.5...5.0, step: 0.5)
                            .tint(Theme.shadeBright)
                        Text(String(format: "%.1fs", silenceDuration))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.text(0.6))
                            .frame(width: 36)
                    }
                    .onChange(of: silenceDuration) { _, newVal in
                        recorder.silenceDuration = newVal
                    }
                }
            }

            // 关闭按钮
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showPanel = false }
            } label: {
                Text("完成")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Theme.surface(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .glass(radius: 20)
        .padding(.horizontal, 24)
    }
}

/// 会议实时纪要：对实时转写滚动做抽取式摘要（防抖，避免每次渲染都做 NLP）。
struct LiveSummaryPanel: View {
    let text: String
    @State private var summary: MeetingSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.shadeDeep)
                Text("实时纪要").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text(0.7))
            }
            if let s = summary, !s.keyPoints.isEmpty {
                ForEach(Array(s.keyPoints.prefix(4).enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .top, spacing: 5) {
                        Text("•").foregroundStyle(Theme.shared.accent.opacity(0.85))
                        Text(p).font(.system(size: 13)).foregroundStyle(Theme.text(0.85))
                    }
                }
            } else {
                Text("等待更多内容…").font(.system(size: 13)).foregroundStyle(Theme.text(0.3))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .glass(radius: 18)
        .task(id: text) {
            // 防抖 0.5s：文本变化时取消上一次任务，避免高频 NLP
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            let t = text
            let result = await Task.detached(priority: .utility) {
                SummaryEngine.summarize(text: t, duration: 0)
            }.value
            guard !Task.isCancelled else { return }
            summary = result
        }
    }
}

/// 录制事件 toast 的挂载 modifier（抽出来避免 RecorderView.body 类型检查超时）
struct RecorderToastModifier: ViewModifier {
    @ObservedObject var center: RecorderToastCenter
    let recorder: AudioRecorder

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                RecorderToast(message: center.message)
                    .padding(.top, 8)
                    .zIndex(30)
            }
            .onAppear { center.attach(recorder) }
            .onChange(of: recorder.isPaused) { _, _ in center.sync() }
            .onChange(of: recorder.segmentsSaved) { _, _ in center.sync() }
            .onChange(of: recorder.markerItems.count) { _, _ in center.sync() }
            .onChange(of: recorder.isClipping) { _, _ in center.sync() }
            .onChange(of: recorder.isRecording) { _, rec in
                if rec { center.reset() }
            }
    }
}
