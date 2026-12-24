import Foundation
import MailCore
import Observation

nonisolated enum JevSettingsError: Error {
    case invalidKey, keychain
}

@Observable
final class JevSettings {
    private(set) var enabledSince: Date?
    private(set) var mayHoldKey: Bool
    @ObservationIgnored var onChange: (() -> Void)?
    let account: String
    private let enabledKey: String
    private let heldKey: String
    private let defaults: UserDefaults
    private let vault: any JevSecrets
    @ObservationIgnored private var revocations = 0
    @ObservationIgnored private var lastChange: Task<Void, any Error>?

    convenience init(identity: MailIdentity, defaults: UserDefaults, vault: any JevSecrets = JevVault()) {
        let account = identity.directory(under: URL(filePath: "/")).lastPathComponent
        self.init(account: account, defaults: defaults, vault: vault)
    }

    init(account: String, defaults: UserDefaults, vault: any JevSecrets) {
        self.account = account
        enabledKey = "jev.enabledSince." + account
        heldKey = "jev.mayHoldKey." + account
        self.defaults = defaults
        self.vault = vault
        enabledSince = defaults.object(forKey: enabledKey) as? Date
        mayHoldKey = defaults.bool(forKey: heldKey)
    }

    func enable(key input: String) async throws {
        try Task.checkCancellation()
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw JevSettingsError.invalidKey
        }
        let consent = revocations
        let pending = enqueue { [self] in
            try Task.checkCancellation()
            guard consent == revocations else { throw CancellationError() }
            let heldBefore = mayHoldKey
            setMayHoldKey(true)
            do {
                try await vault.store(key, for: account)
            } catch {
                setMayHoldKey(heldBefore)
                throw JevSettingsError.keychain
            }
            guard consent == revocations else { throw CancellationError() }
            if Task.isCancelled {
                setEnabled(nil)
                try await removeKey()
                throw CancellationError()
            }
            setEnabled(.now)
        }
        try await withTaskCancellationHandler {
            try await pending.value
        } onCancel: {
            pending.cancel()
        }
    }

    func disable() async throws {
        revocations += 1
        setEnabled(nil)
        try await enqueue { [self] in try await removeKey() }.value
    }

    private func removeKey() async throws {
        do {
            try await vault.forget(account)
            setMayHoldKey(false)
        } catch {
            setMayHoldKey(true)
            throw JevSettingsError.keychain
        }
    }

    func classifier() -> any FocusClassifier {
        JevClassifier { [self] in try await currentKey() }
    }

    private func currentKey() async throws -> String {
        guard enabledSince != nil else { throw FocusFailure.unauthorized }
        let consent = revocations
        let key = try await vault.load(account)
        guard consent == revocations else { throw CancellationError() }
        guard let key else { throw FocusFailure.unauthorized }
        return key
    }

    private func enqueue(_ change: @escaping () async throws -> Void) -> Task<Void, any Error> {
        let previous = lastChange
        let next = Task {
            _ = await previous?.result
            try await change()
        }
        lastChange = next
        return next
    }

    private func setEnabled(_ date: Date?) {
        defaults.set(date, forKey: enabledKey)
        enabledSince = date
        onChange?()
    }

    private func setMayHoldKey(_ held: Bool) {
        defaults.set(held, forKey: heldKey)
        mayHoldKey = held
    }
}
