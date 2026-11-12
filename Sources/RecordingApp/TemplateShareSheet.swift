import SwiftUI

/// 模板分享面板：生成分享链接 + 二维码，并支持粘贴链接导入。
struct TemplateShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: SummaryTemplateStore

    /// 分享的模板（默认当前模板）
    let templates: [SummaryTemplate]

    @State private var link: String = ""
    @State private var pasteText: String = ""
    @State private var importedName: String?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // 二维码
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "扫码或复制链接"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text(0.75))
                        HStack {
                            Spacer()
                            QRCodeGenerator.view(for: link, size: 180)
                            Spacer()
                        }
                        .padding(.vertical, 4)

                        // 链接文本
                        Text(link)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.text(0.5))
                            .lineLimit(3)
                            .textSelection(.enabled)
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: 9))
                    }

                    // 操作
                    HStack(spacing: 8) {
                        Button { copyLink() } label: {
                            Label(String(localized: "复制链接"), systemImage: "doc.on.doc")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.shared.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Theme.shared.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)

                        Button { exportQRCode() } label: {
                            Label(String(localized: "保存二维码"), systemImage: "square.and.arrow.down")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.shared.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Theme.shared.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }

                    Divider()

                    // 粘贴导入
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "从链接导入"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text(0.75))
                        TextField(String(localized: "粘贴 recordingapp://template?d=…"), text: $pasteText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.text())
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .padding(10)
                            .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: 10))

                        if let errorText {
                            Text(errorText)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.text(0.55))
                        }
                        if let importedName {
                            Label(importedName, systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.shared.accent)
                        }

                        Button { importFromPaste() } label: {
                            Text(String(localized: "导入"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Theme.shared.accent, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(20)
            }
            .navigationTitle(String(localized: "分享模板"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "完成")) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #else
        .presentationDetents([.large])
        #endif
        .onAppear {
            link = TemplateShareLink.encode(templates) ?? ""
        }
    }

    private func copyLink() {
        #if os(iOS)
        UIPasteboard.general.string = link
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        #endif
    }

    private func exportQRCode() {
        guard let data = QRCodeExporter.pngData(for: link) else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("模板二维码.png")
        try? data.write(to: url, options: .atomic)
        #if os(iOS)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first?.windows.first?
            .rootViewController?.present(vc, animated: true)
        #elseif os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    private func importFromPaste() {
        errorText = nil
        importedName = nil
        do {
            let parsed = try TemplateShareLink.decode(pasteText)
            let n = store.importTemplates(parsed)
            if let first = parsed.first {
                store.currentID = first.id
                importedName = String(localized: "已导入「\(first.name)」")
            }
            pasteText = ""
            _ = n
        } catch {
            errorText = error.localizedDescription
        }
    }
}
