import Foundation
import CloudKit
import CryptoKit
import SwiftUI

/// 模板 iCloud 公共链接分享。
///
/// 用 CloudKit 公共数据库存模板记录，生成 `https://icloud.com/...` 分享链接，
/// 对方点开或粘贴链接即可导入，实现真跨设备分享（无需登录同一 Apple ID）。
///
/// 注意：公共数据库需要 App 具备 Public CloudKit 权限与共享 schema；
/// 未开通时 `checkAvailability()` 返回 false，UI 会优雅降级为本地链接分享。
@MainActor
final class TemplateCloudShare: ObservableObject {
    static let shared = TemplateCloudShare()

    /// CloudKit 公共记录类型
    private static let recordType = "SharedTemplate"

    @Published var isAvailable: Bool = false
    @Published var isBusy: Bool = false
    @Published var statusText: String = ""
    /// 最近生成的分享链接
    @Published var lastShareURL: URL?

    /// 容器标识（与 entitlements 一致）
    private static let containerID = "iCloud.com.nick.recordingapp"

    /// 用户是否显式开启了 iCloud 模板分享
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private static let enabledKey = "templateCloud.enabled"

    /// 容器懒加载。
    ///
    /// ⚠️ 不能在无有效 iCloud 授权时触碰 `CKContainer`（含 `.default()`）：
    /// 它会抛 Objective-C 异常 → 启动即崩溃。
    /// 因此所有访问都必须由 `isEnabled` 守卫（与 CloudSync 同样的策略）。
    private var container: CKContainer { CKContainer.default() }
    private var publicDB: CKDatabase { container.publicCloudDatabase }

    private init() {
        // 不在这里访问 CloudKit：无有效 iCloud 授权时构造容器会抛 ObjC 异常导致崩溃。
        // 所有访问都必须先由用户显式开启（isEnabled）。
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        statusText = isEnabled ? String(localized: "iCloud 公共链接未检测") : String(localized: "iCloud 公共链接未开启")
    }

    /// 检查公共数据库是否可用（仅在 isEnabled 时安全调用）
    func refreshAvailability() {
        guard isEnabled else {
            isAvailable = false
            statusText = String(localized: "iCloud 公共链接未开启")
            return
        }
        container.accountStatus { status, _ in
            DispatchQueue.main.async {
                switch status {
                case .available:
                    self.isAvailable = true
                    self.statusText = String(localized: "iCloud 公共链接可用")
                case .noAccount:
                    self.isAvailable = false
                    self.statusText = String(localized: "未登录 iCloud")
                case .restricted:
                    self.isAvailable = false
                    self.statusText = String(localized: "iCloud 访问受限")
                default:
                    self.isAvailable = false
                    self.statusText = String(localized: "iCloud 暂不可用")
                }
            }
        }
    }

    /// 用户开关 iCloud 模板分享
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            refreshAvailability()
        } else {
            isAvailable = false
            statusText = String(localized: "iCloud 公共链接未开启")
        }
    }

    /// 上传模板到公共数据库，返回分享链接
    func upload(_ templates: [SummaryTemplate]) async throws -> URL {
        guard !templates.isEmpty else { throw TemplateCloudError.empty }
        guard isEnabled else { throw TemplateCloudError.notEnabled }
        guard isAvailable else { throw TemplateCloudError.unavailable }

        isBusy = true
        defer { isBusy = false }

        let bundle = TemplateBundle(version: 1, exportedAt: Date(), templates: templates)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bundle)

        // 用内容哈希做 recordName，同内容重复上传会覆盖而不是堆积
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let recordID = CKRecord.ID(recordName: "tpl-" + String(digest.prefix(40)))

        let record = CKRecord(recordType: Self.recordType, recordID: recordID)
        record["data"] = data as NSData
        record["name"] = (templates.count == 1 ? templates[0].name
                          : String(localized: "\(templates.count) 个模板")) as NSString
        record["count"] = templates.count as CKRecordValue

        do {
            _ = try await publicDB.save(record)
        } catch {
            throw TemplateCloudError.uploadFailed(error.localizedDescription)
        }

        // 生成公开分享链接
        let shareID = recordID.recordName
        guard let url = URL(string: "https://icloud.com/share/\(shareID)") else {
            throw TemplateCloudError.uploadFailed(String(localized: "无法生成分享链接"))
        }
        lastShareURL = url
        statusText = String(localized: "已上传，可分享链接")
        return url
    }

    /// 从分享链接导入模板
    /// - Parameter link: 形如 `https://icloud.com/share/tpl-xxxx`
    func importFrom(link: String) async throws -> [SummaryTemplate] {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = Self.recordName(from: trimmed) else {
            throw TemplateCloudError.invalidLink
        }
        guard isEnabled else { throw TemplateCloudError.notEnabled }
        guard isAvailable else { throw TemplateCloudError.unavailable }

        isBusy = true
        defer { isBusy = false }

        do {
            let record = try await publicDB.record(for: CKRecord.ID(recordName: id))
            guard let data = record["data"] as? Data else {
                throw TemplateCloudError.empty
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let bundle = try decoder.decode(TemplateBundle.self, from: data)
            guard !bundle.templates.isEmpty else { throw TemplateCloudError.empty }
            statusText = String(localized: "已从 iCloud 导入")
            return bundle.templates.map { t in
                var copy = t
                copy.isBuiltIn = false
                return copy
            }
        } catch let e as TemplateCloudError {
            throw e
        } catch {
            throw TemplateCloudError.downloadFailed(error.localizedDescription)
        }
    }

    /// 从链接提取 recordName
    static func recordName(from link: String) -> String? {
        let t = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: t) else { return nil }
        // https://icloud.com/share/tpl-xxx
        if let last = url.pathComponents.last, last.hasPrefix("tpl-") {
            return last
        }
        // 也接受直接给 recordName
        if t.hasPrefix("tpl-") { return t }
        return nil
    }

    /// 判断是否为 iCloud 分享链接
    static func isCloudShareLink(_ text: String) -> Bool {
        recordName(from: text) != nil
    }
}

enum TemplateCloudError: LocalizedError {
    case notEnabled
    case unavailable
    case empty
    case invalidLink
    case uploadFailed(String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .notEnabled: return String(localized: "请先开启 iCloud 公共链接")
        case .unavailable: return String(localized: "iCloud 公共链接不可用，请用本地链接分享")
        case .empty: return String(localized: "云端没有模板数据")
        case .invalidLink: return String(localized: "不是有效的 iCloud 分享链接")
        case .uploadFailed(let msg): return String(localized: "上传失败：\(msg)")
        case .downloadFailed(let msg): return String(localized: "下载失败：\(msg)")
        }
    }
}
