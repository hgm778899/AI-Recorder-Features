import Foundation
import CloudKit
import CryptoKit
import SwiftUI

/// 从云端下载的一条录音（音频已落到临时文件）
struct CloudRecording {
    let baseName: String
    let fileName: String
    let tempFileURL: URL
    let title: String
    let createdAt: Date
    let duration: Double
    let transcript: String?
    let markers: [RecordingMarker]
    let segments: [TranscriptSegment]
    let mood: String?
    let tags: [String]
}

/// iCloud 云同步（CloudKit 私有数据库）。默认关闭，需用户手动开启。
///
/// 重要：真正生效需要 App 用 Apple Developer 团队签名并启用 iCloud 能力（CloudKit）。
/// 未配置时 `checkAvailability()` 返回 false，会优雅降级（提示不可用，不崩溃）。
@MainActor
final class CloudSync: ObservableObject {
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }
    @Published var statusText: String = "未开启"
    @Published var isSyncing = false
    @Published var lastSyncDate: Date?

    private static let enabledKey = "cloudSync.enabled"
    private static let recordType = "Recording"

    // ⚠️ 不能在 init 里触碰 CKContainer.default()：
    // 无有效 iCloud 授权时它会抛 Objective-C 异常 → 启动即崩溃。
    // 所有 CloudKit 访问都延迟到真正同步时，且必须 isEnabled == true。
    private var container: CKContainer { CKContainer.default() }
    private var db: CKDatabase { container.privateCloudDatabase }

    init() {
        // 同步已改用 iCloud Drive 文件迁移（无需任何授权）。
        // CloudKit 仅在付费开发者签名环境下可用，这里强制休眠，防止无授权崩溃。
        isEnabled = false
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        statusText = String(localized: "未开启")
    }

    /// 是否登录了 iCloud 且容器可用
    func checkAvailability() async -> Bool {
        do {
            let status = try await container.accountStatus()
            return status == .available
        } catch {
            return false
        }
    }

    func enable() {
        // CloudKit 需付费开发者签名 + iCloud 授权，未配置时调用会直接崩溃，
        // 因此当前构建保持禁用；跨设备同步请使用「存储位置 → iCloud Drive」。
        isEnabled = false
        statusText = String(localized: "CloudKit 需付费开发者签名，当前不可用")
    }

    func disable() {
        isEnabled = false
        statusText = String(localized: "未开启")
        lastSyncDate = nil
        isSyncing = false
    }

    // MARK: - 上传 / 删除

    /// 幂等上传一条录音（recordName 由 baseName 稳定映射）
    func upload(_ r: RecordingStore.Recording) async {
        guard isEnabled else { return }
        guard FileManager.default.fileExists(atPath: r.url.path) else { return }

        let record = CKRecord(recordType: Self.recordType,
                              recordID: CKRecord.ID(recordName: recordName(for: r.baseName)))
        record["title"] = r.title as NSString
        record["createdAt"] = r.createdAt as NSDate
        record["duration"] = r.duration as NSNumber
        record["byteSize"] = r.byteSize as NSNumber
        record["fileName"] = r.fileName as NSString
        if let transcript = r.transcript { record["transcript"] = transcript as NSString }
        if let mood = r.mood { record["mood"] = mood as NSString }
        if !r.tags.isEmpty { record["tags"] = r.tags as NSArray }
        if !r.markers.isEmpty {
            // 结构化标记（带名称/分组），旧版客户端读到的是数组
            record["markers"] = try? JSONEncoder().encode(r.markers) as NSData?
        }
        if !r.segments.isEmpty, let data = try? JSONEncoder().encode(r.segments) {
            record["segments"] = data as NSData
        }
        record["audio"] = CKAsset(fileURL: r.url)

        do {
            _ = try await db.save(record)
        } catch {
            statusText = String(localized: "上传失败：\(error.localizedDescription)")
        }
    }

    func delete(baseName: String) async {
        guard isEnabled else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            db.delete(withRecordID: CKRecord.ID(recordName: recordName(for: baseName))) { _, _ in
                cont.resume()
            }
        }
    }

    // MARK: - 下载全部

    func downloadAll() async throws -> [CloudRecording] {
        let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(value: true))
        let (matchResults, _) = try await db.records(matching: query, resultsLimit: 400)

        var out: [CloudRecording] = []
        for (_, result) in matchResults {
            guard let record = try? result.get() else { continue }
            if let item = makeCloudRecording(from: record) { out.append(item) }
        }
        return out
    }

    // MARK: - 内部

    private func makeCloudRecording(from record: CKRecord) -> CloudRecording? {
        guard let fileName = record["fileName"] as? String, !fileName.isEmpty else { return nil }
        let baseName = (fileName as NSString).deletingPathExtension

        guard let asset = record["audio"] as? CKAsset, let assetURL = asset.fileURL else { return nil }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: assetURL, to: dest)
        } catch {
            return nil
        }

        let segments: [TranscriptSegment] = (record["segments"] as? Data).flatMap {
            try? JSONDecoder().decode([TranscriptSegment].self, from: $0)
        } ?? []

        return CloudRecording(
            baseName: baseName,
            fileName: fileName,
            tempFileURL: dest,
            title: record["title"] as? String ?? baseName,
            createdAt: record["createdAt"] as? Date ?? Date(),
            duration: record["duration"] as? Double ?? 0,
            transcript: record["transcript"] as? String,
            markers: decodeMarkers(record["markers"]),
            segments: segments,
            mood: record["mood"] as? String,
            tags: record["tags"] as? [String] ?? []
        )
    }

    /// 兼容两种云端标记格式：新版为 JSON 编码的结构化数组，旧版为纯 [Double]
    private func decodeMarkers(_ any: Any?) -> [RecordingMarker] {
        if let data = any as? Data,
           let decoded = try? JSONDecoder().decode([RecordingMarker].self, from: data) {
            return decoded
        }
        if let arr = any as? [Double] {
            return arr.map { RecordingMarker(time: $0) }
        }
        if let arr = any as? [NSNumber] {
            return arr.map { RecordingMarker(time: $0.doubleValue) }
        }
        return []
    }

    /// baseName → CloudKit 允许的 ASCII recordName（稳定、唯一）
    private func recordName(for baseName: String) -> String {
        let digest = SHA256.hash(data: Data(baseName.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "rec-" + hex
    }
}
