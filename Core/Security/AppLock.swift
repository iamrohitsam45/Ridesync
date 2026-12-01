import Foundation
import LocalAuthentication
import Observation

/// Face ID / passcode application lock. Locks when the app returns from background if enabled.
@MainActor
@Observable
final class AppLock {
    private(set) var isLocked = false
    private(set) var biometryName = "Face ID"
    var lastError: String?

    private let keychain: KeychainStore
    private static let enabledKey = "appLock.enabled"

    var isEnabled: Bool {
        didSet { try? keychain.setString(isEnabled ? "1" : "0", for: Self.enabledKey) }
    }

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
        self.isEnabled = keychain.string(for: Self.enabledKey) == "1"
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: biometryName = "Touch ID"
        case .opticID: biometryName = "Optic ID"
        default: biometryName = "Face ID"
        }
    }

    var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    func lockIfNeeded() {
        if isEnabled { isLocked = true }
    }

    func unlock() async {
        let context = LAContext()
        context.localizedFallbackTitle = "Use Passcode"
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock RideSync")
            if ok { isLocked = false; lastError = nil }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Verifies the user before enabling the lock so they can't lock themselves out.
    func enable() async -> Bool {
        let context = LAContext()
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Enable \(biometryName) lock")
            if ok { isEnabled = true }
            return ok
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
}
