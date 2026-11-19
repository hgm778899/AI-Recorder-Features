import SwiftUI

/// 场景预设管理页：查看 / 新建 / 编辑 / 删除
struct ScenePresetManagerView: View {
    @ObservedObject private var store = ScenePresetStore.shared
    @ObservedObject private var theme = Theme.shared
    @Environment(\.dismiss) private var dismiss

    @State private var editing: ScenePreset?
    @State private var isNew = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("场景预设")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.text())
                    Text("录音前一键切换整套开关")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.42))
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text(0.55))
                        .frame(width: 28, height: 28)
                        .background(Theme.surface(0.05), in: Circle())
                        .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("场景预设把 AGC、自动分段、实时字幕、实时纪要、语音指令、关键词打点和专业词库打包在一起，录音前一键切换。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 2)

                    ForEach(store.presets) { p in
                        row(p)
                    }

                    Button {
                        isNew = true
                        editing = ScenePreset(id: "custom." + UUID().uuidString,
                                              name: "新场景",
                                              icon: "waveform")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 14))
                            Text("新建场景预设")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
        }
        .background(Theme.pageBackground)
        .sheet(item: $editing) { preset in
            ScenePresetEditor(preset: preset, isNew: isNew) { saved in
                if isNew { store.add(saved) } else { store.update(saved) }
            }
            .presentationDetents([.large])
        }
    }

    private func row(_ p: ScenePreset) -> some View {
        HStack(spacing: 10) {
            Image(systemName: p.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text(0.6))
                .frame(width: 30, height: 30)
                .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(p.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text())
                    if p.isBuiltIn {
                        Text("内置")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.text(0.4))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Theme.surface(0.08), in: Capsule())
                    }
                }
                Text(summary(p))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.4))
                    .lineLimit(2)
            }
            Spacer()
            Button {
                isNew = false
                editing = p
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.icon())
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑 \(p.name)")
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func summary(_ p: ScenePreset) -> String {
        var parts: [String] = []
        if p.enableAGC { parts.append("AGC") }
        if p.liveCaptions { parts.append("字幕") }
        if p.liveSummary { parts.append("实时纪要") }
        if p.voiceCommands { parts.append("语音指令") }
        if p.keywordWatching { parts.append("关键词打点") }
        if p.segmentEvery > 0 { parts.append("每 \(Int(p.segmentEvery / 60)) 分钟分段") }
        else if p.segmentBySilence { parts.append("静音分段") }
        if !p.keywords.isEmpty { parts.append("词: \(p.keywords.prefix(3).joined(separator: "、"))") }
        if !p.hotwords.isEmpty { parts.append("热词 \(p.hotwords.count)") }
        return parts.isEmpty ? "不改动任何开关" : parts.joined(separator: " · ")
    }
}

/// 场景预设编辑
struct ScenePresetEditor: View {
    @ObservedObject private var theme = Theme.shared
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ScenePreset
    private let isNew: Bool
    private let onSave: (ScenePreset) -> Void

    init(preset: ScenePreset, isNew: Bool, onSave: @escaping (ScenePreset) -> Void) {
        _draft = State(initialValue: preset)
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                field("名称") {
                    TextField("场景名", text: $draft.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text())
                        .padding(9)
                        .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                }

                field("图标") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 8)], spacing: 8) {
                        ForEach(ScenePreset.icons, id: \.self) { name in
                            let on = draft.icon == name
                            Image(systemName: name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(on ? Color.white : theme.accent)
                                .frame(width: 40, height: 36)
                                .background(on ? theme.accent : theme.accent.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                                .onTapGesture { draft.icon = name }
                        }
                    }
                }

                field("录音开关") {
                    VStack(spacing: 6) {
                        toggle("自动增益（稳音量）", isOn: $draft.enableAGC)
                        toggle("实时字幕", isOn: $draft.liveCaptions)
                        toggle("实时纪要", isOn: $draft.liveSummary)
                        toggle("语音指令", isOn: $draft.voiceCommands)
                        toggle("关键词自动打点", isOn: $draft.keywordWatching)
                        toggle("静音自动分段", isOn: $draft.segmentBySilence)
                    }
                }

                field("固定分段（分钟，0 = 不分段）") {
                    HStack {
                        Slider(value: $draft.segmentEvery, in: 0...60, step: 5) {
                            Text("分段")
                        }
                        .tint(theme.accent)
                        Text(draft.segmentEvery > 0 ? "\(Int(draft.segmentEvery / 60)) 分钟" : "关")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text(0.7))
                            .frame(width: 58, alignment: .trailing)
                    }
                }

                field("关键词（逗号分隔）") {
                    TextField("重点, 决定, 待办", text: Binding(
                        get: { draft.keywords.joined(separator: ",") },
                        set: { draft.keywords = ScenePreset.splitWords($0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text())
                    .padding(9)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                }

                field("专业词库（逗号分隔）") {
                    TextField("黄山话, 徽语, 产品名", text: Binding(
                        get: { draft.hotwords.joined(separator: ",") },
                        set: { draft.hotwords = ScenePreset.splitWords($0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text())
                    .padding(9)
                    .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 10) {
                    if !isNew && !draft.isBuiltIn {
                        Button {
                            ScenePresetStore.shared.remove(id: draft.id)
                            dismiss()
                        } label: {
                            Text("删除")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 16).padding(.vertical, 9)
                                .background(Color.red.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button {
                        onSave(draft)
                        dismiss()
                    } label: {
                        Text("保存")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20).padding(.vertical, 9)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.top, 4)
            }
            .padding(18)
        }
        .background(Theme.pageBackground)
        .navigationTitle(isNew ? "新建场景" : "编辑场景")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text(0.45))
            content()
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text(0.85))
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(theme.accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}
