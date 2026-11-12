import Foundation
#if os(iOS)
import Contacts
import UIKit
#elseif os(macOS)
import Contacts
#endif

/// 把聚类结果写入系统通讯录（Contacts 框架）。
///
/// 与 vCard 导出的区别：vCard 是文件（用户自己导入），这里是**直接写入系统通讯录**。
/// 需要用户授权通讯录访问；未授权时优雅降级为提示。
enum ContactsWriter {

    enum WriteError: LocalizedError {
        case noClusters
        case denied
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noClusters: return String(localized: "没有可写入的说话人")
            case .denied: return String(localized: "没有通讯录权限，请在系统设置里开启")
            case .failed(let msg): return String(localized: "写入通讯录失败：\(msg)")
            }
        }
    }

    /// 写入结果
    struct Result {
        /// 成功写入的数量
        var written: Int = 0
        /// 跳过（已存在同名）的数量
        var skipped: Int = 0
        /// 明细
        var details: [String] = []
    }

    /// 请求权限
    static func requestAccess() async -> Bool {
        let store = CNContactStore()
        // 已有权限直接返回
        let status = CNContactStore.authorizationStatus(for: .contacts)
        switch status {
        case .authorized, .limited:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { cont in
                store.requestAccess(for: .contacts) { granted, _ in
                    cont.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    /// 把聚类结果写入通讯录
    ///
    /// - Parameters:
    ///   - clusters: 聚类结果
    ///   - skipExisting: 已存在同名联系人时跳过（避免重复）
    /// - Returns: 写入结果
    @discardableResult
    static func write(clusters: [SpeakerClustering.Cluster],
                      skipExisting: Bool = true) async throws -> Result {
        guard !clusters.isEmpty else { throw WriteError.noClusters }
        guard await requestAccess() else { throw WriteError.denied }

        let store = CNContactStore()
        var result = Result()
        let keys: [CNKeyDescriptor] = [CNContactGivenNameKey as CNKeyDescriptor,
                                        CNContactOrganizationNameKey as CNKeyDescriptor,
                                        CNContactNoteKey as CNKeyDescriptor]

        // 取出已有联系人姓名（用于去重）
        var existing = Set<String>()
        if skipExisting {
            let req = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey as CNKeyDescriptor])
            try? store.enumerateContacts(with: req) { contact, _ in
                existing.insert(contact.givenName)
            }
        }

        for c in clusters {
            if skipExisting, existing.contains(c.name) {
                result.skipped += 1
                result.details.append("\(c.name)：已存在，跳过")
                continue
            }
            let contact = CNMutableContact()
            contact.givenName = c.name
            contact.organizationName = "AI录音"
            let sources = c.samples.map { $0.rawSpeaker }.joined(separator: "、")
            contact.note = String(localized: "出现在 \(c.recordingCount) 条录音 · 说话 \(formatDuration(c.totalDuration)) · 来源：\(sources)")

            let request = CNSaveRequest()
            request.add(contact, toContainerWithIdentifier: nil)
            do {
                try store.execute(request)
                result.written += 1
                result.details.append("\(c.name)：已写入")
            } catch {
                result.details.append("\(c.name)：写入失败")
            }
        }
        return result
    }
}
