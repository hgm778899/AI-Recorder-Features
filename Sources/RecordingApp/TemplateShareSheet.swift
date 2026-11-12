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
    @State private var scanning = false
    @ObservedObject private var cloudShare = TemplateCloudShare.shared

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
                        // 扫码导入（仅支持时显示）
                        if QRScannerSupport.isAvailable {
                            Button { scanning = true } label: {
                                Label(String(localized: "扫码导入"), systemImage: "qrcode.viewfinder")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.shared.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(Theme.shared.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }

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

                    // iCloud 公共链接（真跨设备）
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "icloud")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.shared.accent)
                            Text(String(localized: "iCloud 公共链接"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.text(0.75))
                            Spacer()
                            if cloudShare.isBusy {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        Text(String(localized: "上传到 iCloud 公共数据库，对方用任意设备打开链接即可导入，无需同一 Apple ID。"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text(0.4))

                        // 开关：未开启前不触碰 CloudKit（无授权时构造容器会崩溃）
                        Toggle(String(localized: "启用 iCloud 公共链接"), isOn: Binding(
                            get: { cloudShare.isEnabled },
                            set: { cloudShare.setEnabled($0) }
                        ))
                        .toggleStyle(.switch)
                        .font(.system(size: 12))
                        .tint(Theme.shared.accent)

                        Button {
                            uploadToCloud()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 11))
                                Text(cloudShare.isAvailable ? String(localized: "上传并生成链接") : String(localized: "上传并生成链接（iCloud 不可用）"))
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundStyle(cloudShare.isAvailable ? Color.white : Theme.text(0.4))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(cloudShare.isAvailable ? Theme.shared.accent : Theme.surface(0.08),
                                        in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(cloudShare.isBusy || !cloudShare.isEnabled)

                        if let cloudURL = cloudShare.lastShareURL {
                            HStack(spacing: 6) {
                                Text(cloudURL.absoluteString)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Theme.text(0.6))
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                                Spacer()
                                Button {
                                    #if os(iOS)
                                    UIPasteboard.general.string = cloudURL.absoluteString
                                    #elseif os(macOS)
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(cloudURL.absoluteString, forType: .string)
                                    #endif
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.shared.accent)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(9)
                            .background(Theme.surface(0.05), in: RoundedRectangle(cornerRadius: 9))
                        }

                        if !cloudShare.statusText.isEmpty {
                            Text(cloudShare.statusText)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.text(0.45))
                        }
                    }

                    Divider()

                    // 粘贴导入
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "从链接导入"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text(0.75))
                        TextField(String(localized: "粘贴 recordingapp://template?d=… 或 iCloud 链接"), text: $pasteText)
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
            // 进入面板时才检测 iCloud（无 iCloud 授权时构造 CKContainer 会抛异常导致崩溃）
            if cloudShare.isEnabled {
                Task { @MainActor in
                    TemplateCloudShare.shared.refreshAvailability()
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $scanning) {
            QRScannerSheet { text in
                scanning = false
                // 扫码得到的内容直接尝试导入
                if TemplateShareLink.isShareLink(text) {
                    pasteText = text
                    importFromPaste()
                } else {
                    errorText = String(localized: "扫到的不是模板分享链接")
                }
            } onCancel: {
                scanning = false
            }
        }
        #else
        .sheet(isPresented: $scanning) {
            QRScannerSheet { text in
                scanning = false
                if TemplateShareLink.isShareLink(text) {
                    pasteText = text
                    importFromPaste()
                } else {
                    errorText = String(localized: "扫到的不是模板分享链接")
                }
            } onCancel: {
                scanning = false
            }
        }
        #endif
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

        // iCloud 公共链接（异步）
        if TemplateCloudShare.isCloudShareLink(pasteText) {
            let text = pasteText
            pasteText = ""
            Task {
                do {
                    let parsed = try await cloudShare.importFrom(link: text)
                    let n = store.importTemplates(parsed)
                    if let first = parsed.first {
                        store.currentID = first.id
                        importedName = String(localized: "已导入「\(first.name)」")
                    }
                    _ = n
                } catch {
                    errorText = error.localizedDescription
                }
            }
            return
        }

        // 本地链接（同步）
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

    /// 上传到 iCloud 公共数据库
    private func uploadToCloud() {
        errorText = nil
        Task {
            do {
                _ = try await cloudShare.upload(templates)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
