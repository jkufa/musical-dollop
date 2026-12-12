import Foundation
import MailCore
import Observation

@Observable
final class AccountCenter {
    private let vault: any AccountSecrets
    private let root: URL
    private let defaults: UserDefaults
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
        root: URL = URL.applicationSupportDirectory.appending(path: "Delight Mail/Accounts")
    ) {
        self.vault = vault
        self.defaults = defaults
        self.root = root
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
        let prepared = try await ConnectedMailbox.prepare(identity, store: store, folder: folder, connect: connect)
        try Task.checkCancellation()
        let mailbox = ConnectedMailbox(identity: identity, store: store)
        let workspace = Workspace(prepared, connection: mailbox)
        if connect {
            try await vault.store(login)
            defaults.set(true, forKey: enabledKey(identity.provider))
            mailbox.lastChecked = .now
            mailbox.nextCheck = Date.now.addingTimeInterval(180)
        }
        workspace.accounts = self
        connected[identity.space] = workspace
        if connect { select(workspace) }
    }

    func forgetUnavailable(_ provider: MailProvider) async throws {
        guard unavailable.contains(provider), connected[provider.space] == nil else { return }
        try await vault.forget(provider)
        defaults.removeObject(forKey: enabledKey(provider))
        unavailable.remove(provider)
    }

    func disconnect(_ workspace: Workspace) async throws {
        guard let connection = workspace.connection, connection.sending == nil,
            workspace.session.outbox.allSatisfy({ $0.state != .queued })
        else { throw AccountError.unavailable }
        let identity = connection.identity
        connection.disconnected = true
        connection.refreshTask?.cancel()
        await connection.refreshTask?.value
        await workspace.library.finishImportsAndSave()
        do {
            guard workspace.library.warning == nil else { throw AccountError.unavailable }
            try await vault.forget(identity.provider)
        } catch {
            connection.disconnected = false
            throw error
        }
        defaults.removeObject(forKey: enabledKey(identity.provider))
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
        case AccountError.keychain: "Couldn’t access the login in Keychain."
        case AccountError.unavailable: "Save drafts and finish or cancel queued sends first."
        case ProviderError.configuration: "Choose the JSON file for a Google Desktop app client."
        case ProviderError.authentication: "Sign-in failed. Check your app password or Google permissions."
        case ProviderError.invalidAddress: "Check the email addresses and reply details."
        case ProviderError.cancelled, is CancellationError: "Sign-in cancelled."
        case ProviderError.uncertain: "Delivery unconfirmed. Check with your provider before sending again."
        case ProviderError.refused: "Message declined. Check the Outbox."
        default: sending ? "Couldn’t send. Check the Outbox." : "Couldn’t refresh mail. Check your connection."
        }
    }
}
