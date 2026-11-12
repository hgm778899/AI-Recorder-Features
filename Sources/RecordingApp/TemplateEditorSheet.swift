import SwiftUI
import UniformTypeIdentifiers

/// 纪要模板编辑：新建 / 修改模板的分区与提示词。
struct TemplateEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: SummaryTemplateStore

    /// 正在编辑的模板（nil = 新建）
    @State var template: SummaryTemplate
    /// 是否为新建
    let isNew: Bool

    init(store: SummaryTemplateStore, editing template: SummaryTemplate? = nil) {
        self.store = store
        if let t = template {
            self.template = t
            self.isNew = false
        } else {
            let base = store.current
            self.template = SummaryTemplate(name: String(localized: "我的模板"),
                                           icon: base.icon,
                                           sections: base.sections,
                                           prompt: base.prompt,
                                           isBuiltIn: false)
            self.isNew = true
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(localized: "基本信息")) {
                    TextField(String(localized: "模板名称"), text: $template.name)
                    HStack {
                        Text(String(localized: "图标"))
                        Spacer()
                        IconPicker(icon: $template.icon)
                    }
                }

                Section {
                    ForEach(template.sections) { section in
                        HStack {
                            Image(systemName: section.kind.icon)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.shared.accent)
                                .frame(width: 20)
                            TextField(String(localized: "分区标题"), text: Binding(
                                get: { section.title },
                                set: { newValue in
                                    if let i = template.sections.firstIndex(where: { $0.id == section.id }) {
                                        template.sections[i].title = newValue
                                    }
                                }
                            ))
                        }
                    }
                    .onDelete { offsets in
                        template.sections.remove(atOffsets: offsets)
                    }

                    Menu {
                        ForEach(SummarySection.Kind.allCases, id: \.self) { kind in
                            Button {
                                template.sections.append(
                                    SummarySection(kind: kind, title: kind.fieldName))
                            } label: {
                                Label(kind.fieldName, systemImage: kind.icon)
                            }
                        }
                    } label: {
                        Label(String(localized: "添加分区"), systemImage: "plus.circle")
                    }
                } header: {
                    Text(String(localized: "包含分区"))
                } footer: {
                    Text(String(localized: "分区顺序即导出顺序，可左右拖动调整。"))
                }

                Section(String(localized: "提示词")) {
                    TextEditor(text: $template.prompt)
                        .font(.system(size: 12))
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle(isNew ? String(localized: "新建模板") : String(localized: "编辑模板"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "保存")) { save() }
                        .disabled(template.name.trimmingCharacters(in: .whitespaces).isEmpty
                                  || template.sections.isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #else
        .presentationDetents([.large])
        #endif
    }

    private func save() {
        var t = template
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        t.isBuiltIn = false
        if isNew {
            store.customTemplates.append(t)
            store.currentID = t.id
        } else {
            store.update(t)
        }
        dismiss()
    }
}

/// SF Symbol 图标选择器
struct IconPicker: View {
    @Binding var icon: String

    private let choices = [
        "person.3.fill", "mic.fill", "arrow.triangle.2.circlepath", "doc.text.fill",
        "brain.head.profile", "lightbulb.fill", "list.bullet.rectangle",
        "bubble.left.and.bubble.right.fill", "graduationcap.fill", "hand.raised.fill",
        "flag.fill", "checkmark.seal.fill", "target", "sparkles"
    ]

    var body: some View {
        Menu {
            ForEach(choices, id: \.self) { c in
                Button {
                    icon = c
                } label: {
                    Label(c, systemImage: c)
                }
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Theme.shared.accent)
                .frame(width: 28, height: 28)
                .background(Theme.shared.accent.opacity(0.12), in: Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
    }
}

/// 纪要模板导入面板：选文件 → 预览 → 导入
struct TemplateImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: SummaryTemplateStore

    @State private var pending: [SummaryTemplate] = []
    @State private var errorText: String?
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        isImporting = true
                    } label: {
                        Label(String(localized: "选择 JSON 文件…"), systemImage: "folder")
                    }
                } header: {
                    Text(String(localized: "导入模板"))
                } footer: {
                    Text(String(localized: "支持导出的 JSON 模板文件，可一次导入多个模板。"))
                }

                if !pending.isEmpty {
                    Section(String(localized: "待导入（\(pending.count)）")) {
                        ForEach(pending) { t in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Image(systemName: t.icon)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.shared.accent)
                                    Text(t.name).font(.system(size: 13, weight: .medium))
                                }
                                Text(t.sections.map(\.title).joined(separator: " / "))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.text(0.45))
                            }
                        }
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text(0.6))
                    }
                }
            }
            .navigationTitle(String(localized: "导入模板"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "导入")) { performImport() }
                        .disabled(pending.isEmpty)
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    load(url)
                case .failure(let err):
                    errorText = err.localizedDescription
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func load(_ url: URL) {
        errorText = nil
        let needsStop = url.startAccessingSecurityScopedResource()
        defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            pending = try store.importData(data)
        } catch {
            errorText = error.localizedDescription
            pending = []
        }
    }

    private func performImport() {
        let n = store.importTemplates(pending)
        if let first = pending.first { store.currentID = first.id }
        dismiss()
        NotificationCenter.default.post(name: .templateImportCompleted, object: n)
    }
}

extension Notification.Name {
    static let templateImportCompleted = Notification.Name("summary.template.importCompleted")
}
