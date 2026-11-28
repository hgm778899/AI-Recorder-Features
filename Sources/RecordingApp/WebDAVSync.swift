import Foundation
import Security

/// WebDAV 网盘同步（坚果云 / Nextcloud / 任意 WebDAV）。
/// 账号存 UserDefaults，密码存 Keychain。
@MainActor
final class WebDAVSync: ObservableObject {
    static let shared = WebDAVSync()

    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "webdav.url") }
    }
    @Published var username: String {
        didSet { UserDefaults.standard.set(username, forKey: "webdav.user") }
    }
    @Published var remoteDir: String {
        didSet { UserDefaults.standard.set(remoteDir, forKey: "webdav.dir") }
    }
    @Published var isSyncing = false
    @Published var statusText = ""

    init() {
        serverURL = UserDefaults.standard.string(forKey: "webdav.url") ?? ""
        username = UserDefaults.standard.string(forKey: "webdav.user") ?? ""
        remoteDir = UserDefaults.standard.string(forKey: "webdav.dir") ?? "RecordingApp"
    }

    var password: String {
        get { Keychain.read("webdav.password") ?? "" }
        set { Keychain.save("webdav.password", value: newValue) }
    }

    var isConfigured: Bool {
        !serverURL.isEmpty && !username.isEmpty && !password.isEmpty
    }

    private var authHeader: String {
        let raw = "\(username):\(password)"
        return "Basic " + Data(raw.utf8).base64EncodedString()
    }

    private func endpoint(_ path: String) -> URL? {
        var base = serverURL.trimmingCharacters(in: .whitespaces)
        if !base.hasSuffix("/") { base += "/" }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        // 地址非法时返回 nil（调用点已用 guard 处理），不能强解包 —— 会崩
        return URL(string: base + encoded)
    }

    // MARK: - 连接测试
    func testConnection() async -> Bool {
        guard let url = endpoint("") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.setValue("1", forHTTPHeaderField: "Depth")
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (200...299).contains(code) || code == 207
        } catch { return false }
    }

    // MARK: - 上传全部录音
    func uploadAll(store: RecordingStore) async {
        guard isConfigured else { statusText = String(localized: "请先配置 WebDAV"); return }
        isSyncing = true
        defer { isSyncing = false }

        // 建目录
        if let dirURL = endpoint(remoteDir + "/") {
            var mk = URLRequest(url: dirURL)
            mk.httpMethod = "MKCOL"
            mk.setValue(authHeader, forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: mk)
        }

        var done = 0
        for rec in store.recordings {
            guard var data = try? Data(contentsOf: rec.url) else { continue }
            var name = rec.fileName
            if CryptoBox.isReady {
                guard let enc = try? CryptoBox.encrypt(data) else { continue }
                data = enc
                name += ".enc"
            }
            guard let url = endpoint(remoteDir + "/" + name) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
            req.httpBody = data
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                if (200...299).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) { done += 1 }
            } catch { continue }
        }
        statusText = String(localized: "已上传 \(done)/\(store.recordings.count) 条到 WebDAV") + (CryptoBox.isReady ? "（已加密）" : "")
    }

    // MARK: - 拉取并解密
    func pullAll(store: RecordingStore) async {
        guard isConfigured else { statusText = String(localized: "请先配置 WebDAV"); return }
        isSyncing = true
        defer { isSyncing = false }
        guard let dirURL = endpoint(remoteDir + "/") else { return }
        var prop = URLRequest(url: dirURL)
        prop.httpMethod = "PROPFIND"
        prop.setValue(authHeader, forHTTPHeaderField: "Authorization")
        prop.setValue("1", forHTTPHeaderField: "Depth")
        guard let (data, _) = try? await URLSession.shared.data(for: prop),
              let xml = String(data: data, encoding: .utf8) else { statusText = String(localized: "列表失败"); return }
        let hrefs = xml.components(separatedBy: "<").compactMap { seg -> String? in
            guard seg.lowercased().hasPrefix("d:href>") || seg.lowercased().hasPrefix("href>") else { return nil }
            let body = seg.drop(while: { $0 != ">" }).dropFirst()
            let href = body.prefix(while: { $0 != "<" })
            return String(href)
        }
        var done = 0
        for href in hrefs where href.hasSuffix(".enc") || href.hasSuffix(".m4a") {
            let name = href.split(separator: "/").last.map(String.init) ?? href
            guard let fileURL = URL(string: href.hasPrefix("http") ? href : (serverURL.hasSuffix("/") ? serverURL + href : serverURL + "/" + href)) else { continue }
            var req = URLRequest(url: fileURL)
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
            guard var body = try? await URLSession.shared.data(for: req).0 else { continue }
            var outName = name
            if name.hasSuffix(".enc") {
                guard CryptoBox.isReady, let dec = try? CryptoBox.decrypt(body) else { continue }
                body = dec
                outName = String(name.dropLast(4))
            }
            let dst = store.storageFolder.appendingPathComponent(outName)
            if (try? body.write(to: dst)) != nil { done += 1 }
        }
        if done > 0 { store.reload() }
        statusText = String(localized: "已拉取 \(done) 条") + (CryptoBox.isReady ? "（已解密）" : "")
    }
}

// MARK: - Keychain 小工具
enum Keychain {
    static func save(_ key: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
