import SwiftUI

/// 从飞书妙记导入：粘贴妙记链接 → 下载音视频 → 写入文字记录
struct MinuteImportSheet: View {
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var importer = MinuteImporter.shared
    @ObservedObject private var feishu = FeishuAPI.shared
    @ObservedObject private var theme = Theme.shared
    @Environment(\.dismiss) private var dismiss

    /// 导入成功回调（参数为录音标题）
    var onImported: (String) -> Void

    @State private var link = ""
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text("从飞书妙记导入")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text())
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.icon(0.5))
                }
                .buttonStyle(.plain)
            }

            Text("粘贴妙记链接（https://…/minutes/…）或 24 位 Token，会自动下载音视频并写入文字记录。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.text(0.45))
                .fixedSize(horizontal: false, vertical: true)

            TextField("妙记链接或 Token", text: $link)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text())
                .padding(10)
                .background(Theme.surface(0.06), in: RoundedRectangle(cornerRadius: 8))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                #endif

            if !feishu.isConfigured {
                Text("请先在 设置 › 同步与集成 › 飞书应用 里填写 App ID 和 App Secret。")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if importer.isImporting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(importer.progressText)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text(0.55))
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button {
                    startImport()
                } label: {
                    Text(importer.isImporting ? "导入中…" : "开始导入")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(theme.accent, in: Capsule())
                        .opacity(canStart ? 1 : 0.4)
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.pageBackground)
        #if os(iOS)
        .presentationDetents([.height(380)])
        .presentationDragIndicator(.visible)
        #endif
    }

    private var canStart: Bool {
        !importer.isImporting
            && !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && feishu.isConfigured
    }

    private func startImport() {
        errorText = nil
        let input = link
        Task {
            do {
                let rec = try await importer.importMinute(linkOrToken: input, store: store)
                onImported(rec.title)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
