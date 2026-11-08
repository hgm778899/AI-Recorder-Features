import Foundation
import LocalAuthentication
import SwiftUI

/// 隐私锁：Face ID / Touch ID / 设备密码 解锁 App。
@MainActor
final class PrivacyLock: ObservableObject {
    static let shared = PrivacyLock()
    private static let key = "privacy.enabled"

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.key) }
    }
    @Published var isLocked = false

    init() {
        enabled = UserDefaults.standard.bool(forKey: Self.key)
        isLocked = enabled
    }

    var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "设备密码"
        }
    }

    func lock() {
        if enabled { isLocked = true }
    }

    @discardableResult
    func unlock() async -> Bool {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "使用密码"
        var error: NSError?
        let policy: LAPolicy = .deviceOwnerAuthentication
        guard ctx.canEvaluatePolicy(policy, error: &error) else {
            // 设备未设密码/生物识别，直接放行
            isLocked = false
            return true
        }
        do {
            let ok = try await ctx.evaluatePolicy(policy, localizedReason: "解锁「录音」以查看你的录音")
            if ok { isLocked = false }
            return ok
        } catch {
            return false
        }
    }
}
