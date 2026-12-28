import Foundation
import MailCore
import Security

nonisolated enum ImagePrivacyError: Error {
    case keychain, removal
}

actor ImageCacheVault: ImageCacheSecrets {
    private let service: String

    init(service: String = "com.jkufa.Delight.development.images") {
        self.service = service
    }

    private func item(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func load(_ account: String) throws -> Data? {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let secret = result as? Data else { throw ImagePrivacyError.keychain }
        return secret
    }

    func store(_ secret: Data, for account: String) throws {
        let value: [String: Any] = [
            kSecValueData as String: secret,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        guard SecItemAdd(item(account).merging(value) { $1 } as CFDictionary, nil) == errSecSuccess else {
            throw ImagePrivacyError.keychain
        }
    }

    func forget(_ account: String) throws {
        let status = SecItemDelete(item(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ImagePrivacyError.keychain }
    }
}
