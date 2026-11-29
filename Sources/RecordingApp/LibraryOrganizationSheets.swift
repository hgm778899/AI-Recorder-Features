import SwiftUI

/// 新建手动文件夹
struct NewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = "folder"
    let onCreate: (String, String) -> Void

    private let icons = ["folder", "briefcase", "house", "person", "book", "graduationcap",
                         "heart", "music.note", "mic", "cart", "airplane", "lightbulb"]

    var body: some View {
        VStack(spacing: 16) {
            Text("新建文件夹")
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 18)

            TextField("文件夹名称", text: $name)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 24)

            // 图标选择
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(icons, id: \.self) { name in
                        Button {
                            icon = name
                        } label: {
                            Image(systemName: name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(icon == name ? Theme.shared.accent : Theme.text(0.55))
                                .frame(width: 34, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(icon == name ? Theme.shared.accent.opacity(0.14) : Theme.surface(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(icon == name ? Theme.shared.accent.opacity(0.4) : Theme.hairline,
                                                      lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)
            }

            Button {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                onCreate(trimmed, icon)
                dismiss()
            } label: {
                Text("创建")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.surface(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(name.isEmpty ? Theme.surface(0.08) : Theme.shared.accent))
            }
            .buttonStyle(.plain)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
        }
    }
}

/// 智能收藏夹构建器：组合规则 → 实时预览命中数
struct SmartFolderBuilderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: RecordingStore
    @State private var name = ""
    @State private var requireTranscript = true
    @State private var requireActionItems = false
    @State private var requirePinned = false
    @State private var withinDays: Double = 0      // 0 = 不限
    @State private var minDurationMinutes: Double = 0  // 0 = 不限
    @State private var titleContains = ""

    /// 编辑模式：传入已有收藏夹，初值预填，确认时回调
    var existing: SmartFolder? = nil
    let onCreate: (String, String, SmartFolderRule) -> Void

    /// 规则模板：一键预填常用规则组合
    private struct RuleTemplate: Identifiable {
        let id = UUID()
        let name: String
        let icon: String
        let suggestedName: String
        let rule: SmartFolderRule
    }

    private var templates: [RuleTemplate] {
        [
            RuleTemplate(name: "本周待办", icon: "checklist",
                         suggestedName: "本周待办",
                         rule: SmartFolderRule(requireActionItems: true,
                                               requireTranscript: true,
                                               withinDays: 7)),
            RuleTemplate(name: "长会议", icon: "timer",
                         suggestedName: "长会议（30 分钟+）",
                         rule: SmartFolderRule(requireTranscript: false,
                                               minDuration: 1800)),
            RuleTemplate(name: "未转写", icon: "waveform.badge.exclamationmark",
                         suggestedName: "待转写",
                         rule: SmartFolderRule(requireTranscript: false)),
            RuleTemplate(name: "本周星标", icon: "star.fill",
                         suggestedName: "本周星标",
                         rule: SmartFolderRule(requireTranscript: false,
                                               requirePinned: true,
                                               withinDays: 7)),
        ]
    }

    private func loadExistingIfNeeded() {
        guard let e = existing else { return }
        name = e.name
        requireTranscript = e.rule.requireTranscript
        requireActionItems = e.rule.requireActionItems
        requirePinned = e.rule.requirePinned
        withinDays = Double(e.rule.withinDays ?? 0)
        minDurationMinutes = (e.rule.minDuration.map { $0 / 60 }) ?? 0
        titleContains = e.rule.titleContains
    }

    private func applyTemplate(_ tpl: RuleTemplate) {
        name = tpl.suggestedName
        requireActionItems = tpl.rule.requireActionItems
        requireTranscript = tpl.rule.requireTranscript
        requirePinned = tpl.rule.requirePinned
        withinDays = Double(tpl.rule.withinDays ?? 0)
        minDurationMinutes = (tpl.rule.minDuration.map { $0 / 60 }) ?? 0
        titleContains = tpl.rule.titleContains
    }

    private var rule: SmartFolderRule {
        SmartFolderRule(
            requireActionItems: requireActionItems,
            requireTranscript: requireTranscript,
            requirePinned: requirePinned,
            requireTags: [],
            withinDays: withinDays > 0 ? Int(withinDays) : nil,
            minDuration: minDurationMinutes > 0 ? minDurationMinutes * 60 : nil,
            titleContains: titleContains
        )
    }

    private var previewCount: Int {
        SmartFolderEngine.filter(recordings: store.recordings, by: rule).count
    }

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section("从模板开始") {
                        ForEach(templates) { tpl in
                            Button {
                                applyTemplate(tpl)
                            } label: {
                                Label(tpl.name, systemImage: tpl.icon)
                            }
                        }
                    }
                }
                Section("名称") {
                    TextField("例如：本周待办会议", text: $name)
                }
                Section("匹配条件") {
                    Toggle("已转写", isOn: $requireTranscript)
                    Toggle("含待办事项", isOn: $requireActionItems)
                    Toggle("已加星标", isOn: $requirePinned)
                    Picker("最近", selection: $withinDays) {
                        Text("不限").tag(Double(0))
                        Text("今天").tag(Double(1))
                        Text("7 天").tag(Double(7))
                        Text("30 天").tag(Double(30))
                    }
                    Picker("最短时长", selection: $minDurationMinutes) {
                        Text("不限").tag(Double(0))
                        Text("1 分钟").tag(Double(1))
                        Text("5 分钟").tag(Double(5))
                        Text("15 分钟").tag(Double(15))
                        Text("30 分钟").tag(Double(30))
                    }
                    TextField("标题包含（可选）", text: $titleContains)
                }
                Section {
                    HStack {
                        Text("当前命中")
                        Spacer()
                        Text("\(previewCount) 条")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.shared.accent)
                    }
                } footer: {
                    Text("智能收藏夹是实时规则，新录音满足条件会自动出现，无需手动整理。")
                }
            }
            .onAppear { loadExistingIfNeeded() }
            .navigationTitle(existing == nil ? "智能收藏夹" : "编辑收藏夹")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "创建" : "保存") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onCreate(trimmed, "sparkles", rule)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// 标签管理：重命名（全局替换）/ 合并 / 删除 / 用量统计
struct TagManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: RecordingStore
    @State private var renamingTag: String? = nil
    @State private var renameDraft = ""
    @State private var mergeTargets: Set<String> = []
    @State private var mergeMode = false

    /// 标签用量统计
    private var usage: [String: Int] {
        var counts: [String: Int] = [:]
        for r in store.recordings {
            for t in r.tags { counts[t, default: 0] += 1 }
        }
        return counts
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.allTags.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tag")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Theme.text(0.25))
                        Text("还没有标签")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text(0.5))
                        Text("在录音详情里添加标签后，可在这里重命名或合并")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.4))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if mergeMode {
                            Section {
                                Text("选择要合并的标签（\(mergeTargets.count) 个），点「合并」后统一重命名为一个新标签")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.text(0.55))
                            }
                        }
                        ForEach(store.allTags, id: \.self) { tag in
                            tagRow(tag)
                        }
                    }
                }
            }
            .navigationTitle("标签管理")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if mergeMode {
                        Button("合并") { mergeSelected() }
                            .disabled(mergeTargets.count < 2)
                    } else {
                        Button("合并模式") { mergeMode = true }
                    }
                }
            }
            .alert("合并标签", isPresented: $showMergeNameAlert) {
                TextField("合并后的名称", text: $mergeNameDraft)
                Button("合并") { commitMerge(as: mergeNameDraft) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将 \(mergeTargets.sorted().joined(separator: "、")) 合并为一个标签")
            }
        }
    }

    @ViewBuilder
    private func tagRow(_ tag: String) -> some View {
        if mergeMode {
            Button {
                if mergeTargets.contains(tag) {
                    mergeTargets.remove(tag)
                } else {
                    mergeTargets.insert(tag)
                }
            } label: {
                HStack {
                    Image(systemName: mergeTargets.contains(tag) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(mergeTargets.contains(tag) ? Theme.shared.accent : Theme.text(0.3))
                    Text(tag)
                    Spacer()
                    Text("\(usage[tag] ?? 0)")
                        .foregroundStyle(Theme.text(0.4))
                }
            }
        } else if renamingTag == tag {
            HStack {
                TextField("新名称", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                Button("保存") { rename(tag, to: renameDraft) }
                Button("取消") { renamingTag = nil }
            }
        } else {
            HStack {
                Text(tag)
                Spacer()
                Text("\(usage[tag] ?? 0) 条")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.text(0.4))
                Menu {
                    Button("重命名") {
                        renamingTag = tag
                        renameDraft = tag
                    }
                    Button("删除标签", role: .destructive) { store.removeTagGlobally(tag) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    /// 全局重命名（所有录音上的该标签统一改名）
    private func rename(_ from: String, to newRaw: String) {
        let to = newRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty else { return }
        for rec in store.recordings where rec.tags.contains(from) {
            let updated = rec.tags.map { $0 == from ? to : $0 }
            store.setTags(Array(Set(updated)).sorted(), for: rec)
        }
        renamingTag = nil
    }

    /// 合并选中的标签：弹出统一命名输入
    private func mergeSelected() {
        mergeNameDraft = mergeTargets.sorted().first ?? ""
        showMergeNameAlert = true
    }

    @State private var mergeNameDraft = ""
    @State private var showMergeNameAlert = false

    private func commitMerge(as targetRaw: String) {
        let target = targetRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        for rec in store.recordings {
            let has = rec.tags.contains(where: { mergeTargets.contains($0) })
            guard has else { continue }
            var updated = rec.tags.filter { !mergeTargets.contains($0) }
            if !updated.contains(target) { updated.append(target) }
            store.setTags(updated.sorted(), for: rec)
        }
        mergeTargets.removeAll()
        mergeMode = false
    }
}

/// 批量移动到文件夹
struct BatchMoveSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: RecordingStore
    let targetIDs: Set<UUID>
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("移动 \(targetIDs.count) 条录音到") {
                    Button {
                        store.move(ids: targetIDs, toFolder: nil)
                        onDone()
                        dismiss()
                    } label: {
                        Label("未归档", systemImage: "tray")
                    }
                    ForEach(store.folders, id: \.id) { f in
                        Button {
                            store.move(ids: targetIDs, toFolder: f.id)
                            onDone()
                            dismiss()
                        } label: {
                            Label(f.name, systemImage: f.icon)
                        }
                    }
                }
                Section {
                    NewFolderInline { name, icon in
                        let f = store.createFolder(name: name, icon: icon)
                        store.move(ids: targetIDs, toFolder: f.id)
                        onDone()
                        dismiss()
                    }
                } footer: {
                    Text("也可以先创建一个新文件夹并直接移入。")
                }
            }
            .navigationTitle("移动到文件夹")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

/// 内联新建文件夹行
struct NewFolderInline: View {
    @State private var name = ""
    let onCreate: (String, String) -> Void

    var body: some View {
        HStack {
            Image(systemName: "folder.badge.plus")
                .foregroundStyle(Theme.shared.accent)
            TextField("新文件夹名称", text: $name)
                .textFieldStyle(.roundedBorder)
            Button("创建并移入") {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                onCreate(trimmed, "folder")
            }
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}
