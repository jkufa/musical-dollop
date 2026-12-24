import Foundation
import MailCore
import Observation

@Observable
final class AccountCenter {
    private let vault: any AccountSecrets
    private let root: URL
    private let defaults: UserDefaults
    private let jevVault: any JevSecrets
    private let classifier: (any FocusClassifier)?
    private var samples: Workspace?
    private(set) var connected: [MailSpace: Workspace] = [:]
    private(set) var current: Workspace?
    private(set) var loading = false
    var unavailable: Set<MailProvider> = []
    var presented = false
    var busy: MailProvider?
    var problem: String?
    var undoDelay = 10 {
        didSet {
            for workspace in workspaces { workspace.undoDelay = undoDelay }
        }
    }

    var workspaces: [Workspace] { [samples].compactMap(\.self) + Array(connected.values) }

    init(
        vault: any AccountSecrets = AccountVault(), defaults: UserDefaults = .standard,
        root: URL = URL.applicationSupportDirectory.appending(path: "Delight Mail/Accounts"),
        jevVault: any JevSecrets = JevVault(), classifier: (any FocusClassifier)? = nil
    ) {
        self.vault = vault
        self.defaults = defaults
        self.root = root
        self.jevVault = jevVault
        self.classifier = classifier
    }

    private func enabledKey(_ provider: MailProvider) -> String { "connected." + provider.rawValue }

    func open(sampleFile: DraftFile) async {
        guard !loading, current == nil else { return }
        loading = true
        defer { loading = false }
        let sample = await Workspace.local(file: sampleFile)
        samples = sample
        sample.accounts = self
        for provider in MailProvider.allCases where defaults.bool(forKey: enabledKey(provider)) {
            do {
                guard let login = try await vault.load(provider) else { throw AccountError.keychain }
                try await install(login, connect: false)
            } catch {
                unavailable.insert(provider)
                problem = Self.describe(error)
                presented = true
            }
        }
        select(connected[.work] ?? connected[.personal] ?? sample)
    }

    func install(_ login: AccountLogin, connect: Bool, client: (any MailProviderClient)? = nil) async throws {
        let identity = login.identity
        guard connected[identity.space] == nil else { throw AccountError.unavailable }
        let folder = identity.directory(under: root)
        let store = ConnectedStore(identity: identity, client: client ?? login.client(), folder: folder)
        let savedAlias = identity.provider == .iCloud ? defaults.string(forKey: aliasKey(identity)) : nil
        let alias = try identity.normalizedAlias(savedAlias ?? "")
        let prepared = try await ConnectedMailbox.prepare(
            identity, store: store, folder: folder, connect: connect, alias: alias)
        try Task.checkCancellation()
        let mailbox = ConnectedMailbox(identity: identity, store: store)
        mailbox.alias = alias
        let settings = JevSettings(identity: identity, defaults: defaults, vault: jevVault)
        let review = JevReview(settings: settings, classifier: classifier)
        let workspace = Workspace(prepared, connection: mailbox, jev: review)
        if connect {
            if review.settings.enabledSince != nil { try await review.settings.disable() }
            try await vault.store(login)
            defaults.set(true, forKey: enabledKey(identity.provider))
            mailbox.lastChecked = .now
            mailbox.nextCheck = Date.now.addingTimeInterval(180)
        }
        workspace.accounts = self
        defaults.set(settings.account, forKey: jevAccountKey(identity.provider))
        connected[identity.space] = workspace
        if connect { select(workspace) }
    }

    private func jevAccountKey(_ provider: MailProvider) -> String { "jev.account." + provider.rawValue }

    private func aliasKey(_ identity: MailIdentity) -> String {
        "sender." + identity.directory(under: root).lastPathComponent
    }

    func setAlias(_ input: String, for workspace: Workspace) throws {
        guard let mailbox = workspace.connection, mailbox.identity.provider == .iCloud,
            connected[mailbox.identity.space] === workspace, !mailbox.disconnected, mailbox.sending == nil,
            !workspace.session.outbox.contains(where: { $0.state == .queued })
        else { throw AccountError.unavailable }
        let alias = try mailbox.identity.normalizedAlias(input)
        mailbox.sendingEnabled = false
        defaults.set(alias, forKey: aliasKey(mailbox.identity))
        mailbox.alias = alias
    }

    func forgetUnavailable(_ provider: MailProvider) async throws {
        guard unavailable.contains(provider), connected[provider.space] == nil else { return }
        if let account = defaults.string(forKey: jevAccountKey(provider)) {
            let settings = JevSettings(account: account, defaults: defaults, vault: jevVault)
            if settings.enabledSince != nil || settings.mayHoldKey { try await settings.disable() }
        }
        try await vault.forget(provider)
        defaults.removeObject(forKey: jevAccountKey(provider))
        defaults.removeObject(forKey: enabledKey(provider))
        unavailable.remove(provider)
    }

    func disconnect(_ workspace: Workspace) async throws {
        guard let connection = workspace.connection, connection.sending == nil,
            workspace.session.outbox.allSatisfy({ $0.state != .queued })
        else { throw AccountError.unavailable }
        let identity = connection.identity
        connection.disconnected = true
        workspace.jev?.reset()
        connection.refreshTask?.cancel()
        do {
            if let settings = workspace.jevSettings, settings.enabledSince != nil || settings.mayHoldKey {
                try await settings.disable()
            }
            await connection.refreshTask?.value
            await workspace.library.finishImportsAndSave()
            guard workspace.library.warning == nil else { throw AccountError.unavailable }
            try await vault.forget(identity.provider)
        } catch {
            connection.disconnected = false
            throw error
        }
        defaults.removeObject(forKey: enabledKey(identity.provider))
        defaults.removeObject(forKey: jevAccountKey(identity.provider))
        connected.removeValue(forKey: identity.space)
        if current === workspace, let next = connected.values.first ?? samples { select(next) }
    }

    func select(_ workspace: Workspace) {
        if current !== workspace { current?.library.save() }
        workspace.undoDelay = undoDelay
        current = workspace
    }

    func showSamples() {
        if let samples { select(samples) }
    }

    func switchAccount(to space: MailSpace) {
        guard let workspace = connected[space] else {
            presented = true
            return
        }
        select(workspace)
    }

    func process(now: Date) {
        for workspace in workspaces { workspace.process(now: now) }
    }

    static func describe(_ error: any Error, sending: Bool = false) -> String {
        switch error {
        case let issue as GmailError: issue.message
        case JevSettingsError.keychain: "Suggestions are off. Couldn’t remove the Jev key from Keychain. Try again."
        case AccountError.keychain: "Couldn’t access the login in Keychain."
        case AccountError.unavailable: "Save drafts and finish or cancel queued sends first."
        default: describeProvider(error, sending: sending)
        }
    }

    private static func describeProvider(_ error: any Error, sending: Bool) -> String {
        switch error {
        case ProviderError.configuration: "Choose the JSON file for a Google Desktop app client."
        case ProviderError.authentication:
            "iCloud rejected the login. Check your primary address and app-specific password."
        case ProviderError.invalidAddress: "Check the email addresses and reply details."
        case ProviderError.cancelled, is CancellationError: "Sign-in cancelled."
        case ProviderError.uncertain: "Delivery unconfirmed. Check with your provider before sending again."
        case ProviderError.refused: "Message declined. Check the Outbox."
        default: sending ? "Couldn’t send. Check the Outbox." : "Couldn’t refresh mail. Check your connection."
        }
    }
}
