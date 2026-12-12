import CryptoKit
import Foundation
import MailCore
import Security

nonisolated enum AccountLogin: Codable, Sendable {
    case google(GmailCredentials)
    case apple(address: String, password: String)

    var identity: MailIdentity {
        switch self {
        case .google(let credentials): MailIdentity(provider: .gmail, address: credentials.address)
        case .apple(let address, _): MailIdentity(provider: .iCloud, address: address)
        }
    }

    func client() -> any MailProviderClient {
        switch self {
        case .google(let credentials): GmailClient(credentials: credentials)
        case .apple(let address, let password): ICloudClient(address: address, password: password)
        }
    }
}

nonisolated protocol AccountSecrets: Sendable {
    func load(_ provider: MailProvider) async throws -> AccountLogin?
    func store(_ login: AccountLogin) async throws
    func forget(_ provider: MailProvider) async throws
}

actor AccountVault: AccountSecrets {
    private func key(_ provider: MailProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.jkufa.Delight.development.mail",
            kSecAttrAccount as String: provider.rawValue,
        ]
    }

    func load(_ provider: MailProvider) throws -> AccountLogin? {
        var query = key(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
            let login = try? JSONDecoder().decode(AccountLogin.self, from: data),
            login.identity.provider == provider
        else { throw AccountError.keychain }
        return login
    }

    func store(_ login: AccountLogin) throws {
        var query = key(login.identity.provider)
        query[kSecValueData as String] = try JSONEncoder().encode(login)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw AccountError.keychain }
    }

    func forget(_ provider: MailProvider) throws {
        let status = SecItemDelete(key(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AccountError.keychain }
    }
}

nonisolated enum AccountError: Error {
    case keychain, unavailable
}

extension MailIdentity {
    nonisolated func directory(under root: URL) -> URL {
        let name = provider.rawValue + "/" + address.lowercased()
        let hash = SHA256.hash(data: Data(name.utf8)).map { String(Int($0) + 256, radix: 16).suffix(2) }.joined()
        return root.appending(path: hash, directoryHint: .isDirectory)
    }
}
