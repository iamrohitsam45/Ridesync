import Foundation
import Security

/// Minimal Keychain wrapper for small secrets (e.g. demo session token, app-lock preference).
/// Uses kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly so secrets never sync or migrate to other devices.
struct KeychainStore: Sendable {
    let service: String

    init(service: String = "com.ridesync.app") { self.service = service }

    enum KeychainError: Error { case unexpectedStatus(OSStatus) }

    func set(_ data: Data, for key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    func data(for key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func remove(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }

    func setString(_ value: String, for key: String) throws { try set(Data(value.utf8), for: key) }
    func string(for key: String) -> String? { data(for: key).flatMap { String(data: $0, encoding: .utf8) } }
}
