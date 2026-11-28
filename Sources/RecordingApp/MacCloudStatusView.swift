#if os(macOS)
import SwiftUI

/// iCloud Drive 同步状态：读取文件的云端占位状态，展示已同步 / 待上传 / 占用。
struct MacCloudStatusView: View {
    @EnvironmentObject private var store: RecordingStore
    @ObservedObject private var theme = Theme.shared

    @State private var pendingCount = 0
    @State private var syncedCount = 0
    @State private var isScanning = false
    @State private var lastScan: Date?

    private var isCloud: Bool { store.isInICloudDrive }

    private var totalBytes: Int64 {
        store.recordings.reduce(Int64(0)) { $0 + $1.byteSize }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: isCloud ? "icloud.fill" : "internaldrive")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isCloud ? theme.accent : Theme.text(0.4))
                Text(isCloud ? "iCloud Drive" : "仅本机")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text(0.75))
                Spacer(minLength: 4)
                if isScanning {
                    ProgressView().controlSize(.mini)
                } else {
                    Button {
                        scan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.text(0.4))
                    }
                    .buttonStyle(.plain)
                    .help("重新检查同步状态")
                }
            }

            if isCloud {
                HStack(spacing: 0) {
                    cell("\(syncedCount)", "已同步", tint: theme.accent)
                    divider
                    cell("\(pendingCount)", "待上传",
                         tint: pendingCount > 0 ? Color.orange.opacity(0.9) : Theme.text(0.4))
                    divider
                    cell(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file),
                         "占用", tint: Theme.text(0.6))
                }

                Text(lastScan.map {
                    String(format: String(localized: "上次检查 %@"),
                           $0.formatted(.dateTime.hour().minute()))
                } ?? String(localized: "由系统自动同步"))
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.text(0.28))
            } else {
                Text("录音只保存在本机。可在「设置 → 存储」迁移到 iCloud Drive 实现跨设备同步。")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.text(0.38))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.cardBorder, lineWidth: 1)
        )
        .onAppear { scan() }
        .onChange(of: store.recordings.count) { _, _ in scan() }
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.cardBorder)
            .frame(width: 1, height: 26)
    }

    private func cell(_ value: String, _ label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(LocalizedStringKey(label))
                .font(.system(size: 9))
                .foregroundStyle(Theme.text(0.32))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10)
    }

    /// 读取 iCloud 占位状态：有 .ubiquitousItemDownloadingStatusKey 的为云端文件
    private func scan() {
        guard isCloud else {
            syncedCount = 0
            pendingCount = 0
            lastScan = Date()
            return
        }
        isScanning = true
        let urls = store.recordings.map(\.url)
        Task.detached(priority: .utility) {
            var uploaded = 0
            var pending = 0
            for url in urls {
                guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey]),
                      values.isUbiquitousItem == true else {
                    // 不是云文件：仍在本地等待系统上传
                    pending += 1
                    continue
                }
                let statusKeys: Set<URLResourceKey> = [.ubiquitousItemIsUploadedKey]
                if let cloud = try? url.resourceValues(forKeys: statusKeys),
                   cloud.ubiquitousItemIsUploaded == true {
                    uploaded += 1
                } else {
                    pending += 1
                }
            }
            let finalUploaded = uploaded
            let finalPending = pending
            await MainActor.run {
                syncedCount = finalUploaded
                pendingCount = finalPending
                isScanning = false
                lastScan = Date()
            }
        }
    }
}
#endif
