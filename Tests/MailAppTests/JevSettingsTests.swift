import Foundation
import MailCore
import Testing

@testable import MailApp

private actor FixtureSecrets: JevSecrets {
    enum Step { case load, store, forget }
    struct Refused: Error {}

    private(set) var keys: [String: String] = [:]
    private(set) var loads = 0
    private(set) var writes = 0
    private var refused: Step?
    private var held: Step?
    private var gate: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?

    func refuse(_ step: Step?) { refused = step }
    func hold(_ step: Step) { held = step }
    func empty() { keys = [:] }

    func arrived() async {
        if gate == nil { await withCheckedContinuation { arrival = $0 } }
    }

    func release() {
        gate?.resume()
        gate = nil
    }

    func load(_ account: String) async throws -> String? {
        loads += 1
        try await pass(.load)
        return keys[account]
    }

    func store(_ key: String, for account: String) async throws {
        writes += 1
        try await pass(.store)
        keys[account] = key
    }

    func forget(_ account: String) async throws {
        writes += 1
        try await pass(.forget)
        keys[account] = nil
    }

    private func pass(_ step: Step) async throws {
        if held == step {
            held = nil
            await withCheckedContinuation { continuation in
                gate = continuation
                arrival?.resume()
                arrival = nil
            }
        }
        if refused == step { throw Refused() }
    }
}

@MainActor
struct JevSettingsTests {
    private let secrets = FixtureSecrets()
    private let identity = MailIdentity(provider: .iCloud, address: "reader@example.com")
    private let request = FocusRequest(
        message: FocusMessage(
            id: "one", threadID: "one", sender: "Alex", address: "alex@example.com", subject: "Plans",
            text: "Lunch at noon?"),
        categories: ["Updates"])

    private func withDefaults(_ body: @MainActor (UserDefaults, String) async throws -> Void) async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try await body(defaults, name)
    }

    private func settings(_ defaults: UserDefaults, for identity: MailIdentity? = nil) -> JevSettings {
        JevSettings(identity: identity ?? self.identity, defaults: defaults, vault: secrets)
    }

    @Test func staysOffAndLeavesTheVaultAloneUntilAsked() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            let classifier = settings.classifier()
            #expect(settings.enabledSince == nil)
            #expect(!settings.mayHoldKey)
            await #expect(throws: FocusFailure.unauthorized) { try await classifier.classify(request) }
            #expect(await secrets.loads == 0)
            #expect(await secrets.writes == 0)
        }
    }

    @Test func consentPersistsForOneAccountWithoutTheKey() async throws {
        try await withDefaults { defaults, name in
            let nonce = UUID().uuidString
            let first = settings(defaults)
            var seen: [Date?] = []
            first.onChange = { seen.append(first.enabledSince) }
            try await first.enable(key: "  \(nonce)\n")
            let since = try #require(first.enabledSince)
            #expect(seen == [since])
            #expect(await Array(secrets.keys.values) == [nonce])

            let saved = try #require(defaults.persistentDomain(forName: name))
            #expect(!String(describing: saved).contains(nonce))
            #expect(!String(describing: saved).contains(identity.address))

            let reopened = settings(defaults, for: MailIdentity(provider: .iCloud, address: "Reader@Example.com"))
            #expect(reopened.enabledSince == since)
            #expect(reopened.mayHoldKey)
            for other in [
                MailIdentity(provider: .gmail, address: identity.address),
                MailIdentity(provider: .iCloud, address: "other@example.com"),
            ] {
                let separate = settings(defaults, for: other)
                #expect(separate.enabledSince == nil)
                try await separate.disable()
            }
            #expect(await Array(secrets.keys.values) == [nonce])
            #expect(settings(defaults).enabledSince == since)
        }
    }

    @Test(arguments: ["", " \n", "two words", "line\r\nbreak", "ключ"])
    func rejectsUnusableKeysBeforeSaving(_ key: String) async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            await #expect(throws: JevSettingsError.invalidKey) { try await settings.enable(key: key) }
            #expect(settings.enabledSince == nil)
            #expect(await secrets.writes == 0)
        }
    }

    @Test func cancellingSetupDuringAWriteClearsConsentAndKey() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            await secrets.hold(.store)
            let enabling = Task { try await settings.enable(key: UUID().uuidString) }
            await secrets.arrived()
            enabling.cancel()
            await secrets.release()
            await #expect(throws: CancellationError.self) { try await enabling.value }
            #expect(settings.enabledSince == nil)
            #expect(!settings.mayHoldKey)
            #expect(await secrets.keys.isEmpty)
        }
    }

    @Test func failedSavesKeepThePreviousChoice() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            var changes = 0
            settings.onChange = { changes += 1 }
            await secrets.refuse(.store)
            await #expect(throws: JevSettingsError.keychain) { try await settings.enable(key: "first") }
            #expect(settings.enabledSince == nil)
            #expect(!settings.mayHoldKey)

            await secrets.refuse(nil)
            try await settings.enable(key: "first")
            let since = settings.enabledSince
            await secrets.refuse(.store)
            await #expect(throws: JevSettingsError.keychain) { try await settings.enable(key: "second") }
            #expect(settings.enabledSince == since)
            #expect(await Array(secrets.keys.values) == ["first"])
            #expect(changes == 1)
        }
    }

    @Test func replacingTheKeyStartsANewConsentDate() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            try await settings.enable(key: "first")
            let first = try #require(settings.enabledSince)
            var changes = 0
            settings.onChange = { changes += 1 }
            try await settings.enable(key: "second")
            #expect(try #require(settings.enabledSince) > first)
            #expect(changes == 1)
            #expect(await Array(secrets.keys.values) == ["second"])
        }
    }

    @Test func disablingRevokesBeforeRemovalAndCanRetryAfterRestart() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            try await settings.enable(key: "first")
            var seen: [Date?] = []
            settings.onChange = { seen.append(settings.enabledSince) }
            await secrets.refuse(.forget)
            await secrets.hold(.forget)
            let removal = Task { try await settings.disable() }
            await secrets.arrived()
            #expect(settings.enabledSince == nil)
            #expect(seen == [nil])
            #expect(self.settings(defaults).enabledSince == nil)
            await secrets.release()
            await #expect(throws: JevSettingsError.keychain) { try await removal.value }
            await #expect(throws: FocusFailure.unauthorized) {
                try await settings.classifier().classify(request)
            }
            #expect(await secrets.loads == 0)

            let reopened = self.settings(defaults)
            #expect(reopened.enabledSince == nil)
            #expect(reopened.mayHoldKey)
            await secrets.refuse(nil)
            try await reopened.disable()
            #expect(!reopened.mayHoldKey)
            #expect(await secrets.keys.isEmpty)
            #expect(!self.settings(defaults).mayHoldKey)
        }
    }

    @Test func disablingDuringSetupWins() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            await secrets.hold(.store)
            let setup = Task { try await settings.enable(key: "first") }
            await secrets.arrived()
            #expect(settings.mayHoldKey)
            var revoked = false
            settings.onChange = { revoked = true }
            let removal = Task { try await settings.disable() }
            while !revoked { await Task.yield() }
            await secrets.release()
            await #expect(throws: CancellationError.self) { try await setup.value }
            try await removal.value
            #expect(settings.enabledSince == nil)
            #expect(!settings.mayHoldKey)
            #expect(await secrets.keys.isEmpty)
            #expect(self.settings(defaults).enabledSince == nil)
        }
    }

    @Test func setupDuringRemovalKeepsTheNewKey() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            try await settings.enable(key: "first")
            await secrets.hold(.forget)
            let removal = Task { try await settings.disable() }
            await secrets.arrived()
            let setup = Task { try await settings.enable(key: "second") }
            await Task.yield()
            #expect(settings.enabledSince == nil)
            await secrets.release()
            try await removal.value
            try await setup.value
            #expect(settings.enabledSince != nil)
            #expect(settings.mayHoldKey)
            #expect(await Array(secrets.keys.values) == ["second"])
        }
    }

    @Test func classifierReadsTheKeyOnRequestAndHonorsRevocation() async throws {
        try await withDefaults { defaults, _ in
            let settings = settings(defaults)
            try await settings.enable(key: "first")
            let classifier = settings.classifier()
            #expect(await secrets.loads == 0)

            await secrets.hold(.load)
            let pending = Task { try await classifier.classify(request) }
            await secrets.arrived()
            try await settings.disable()
            try await settings.enable(key: "second")
            await secrets.release()
            await #expect(throws: CancellationError.self) { try await pending.value }
            #expect(await secrets.loads == 1)

            await secrets.empty()
            await #expect(throws: FocusFailure.unauthorized) { try await classifier.classify(request) }
            #expect(await secrets.loads == 2)
        }
    }
}
