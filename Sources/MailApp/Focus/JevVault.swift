import Foundation
import Security

nonisolated protocol JevSecrets: Sendable {
    func load(_ account: String) async throws -> String?
    func store(_ key: String, for account: String) async throws
    func forget(_ account: String) async throws
}

actor JevVault: JevSecrets {
    private func item(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.jkufa.Delight.development.jev",
            kSecAttrAccount as String: account,
        ]
    }

    func load(_ account: String) throws -> String? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8)
        else { throw JevSettingsError.keychain }
        return key
    }

    func store(_ key: String, for account: String) throws {
        let value: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let added = SecItemAdd(item(account).merging(value) { $1 } as CFDictionary, nil)
        if added == errSecSuccess { return }
        guard added == errSecDuplicateItem,
            SecItemUpdate(item(account) as CFDictionary, value as CFDictionary) == errSecSuccess
        else { throw JevSettingsError.keychain }
    }

    func forget(_ account: String) throws {
        let status = SecItemDelete(item(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw JevSettingsError.keychain }
    }
}
