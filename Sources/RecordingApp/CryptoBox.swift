import Foundation
import CryptoKit

/// 端到端加密：同步上传前本地 AES-GCM 加密，密钥由口令派生，云端只见密文。
@MainActor
enum CryptoBox {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "sync.encrypt") }
        set { UserDefaults.standard.set(newValue, forKey: "sync.encrypt") }
    }
    static var passphrase: String {
        get { Keychain.read("sync.passphrase") ?? "" }
        set { Keychain.save("sync.passphrase", value: newValue) }
    }
    static var isReady: Bool { enabled && !passphrase.isEmpty }

    private static func key() -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data(passphrase.utf8)))
    }

    static func encrypt(_ data: Data) throws -> Data {
        let sealed = try AES.GCM.seal(data, using: key())
        guard let combined = sealed.combined else {
            throw NSError(domain: "CryptoBox", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "加密失败")])
        }
        return combined
    }

    static func decrypt(_ data: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: key())
    }
}
