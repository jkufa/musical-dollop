import Foundation
import MailCore
import Observation

public nonisolated struct PreviewAccount: Sendable {
    public let identity: MailIdentity
    public let client: any MailProviderClient

    public init(identity: MailIdentity, client: any MailProviderClient) {
        self.identity = identity
        self.client = client
    }
}

public nonisolated struct MailPreview: Sendable {
    public let accounts: [PreviewAccount]
    public let root: URL
    public let defaultsSuite: String
    public let images: PreviewImages?

    public init(accounts: [PreviewAccount], root: URL, defaultsSuite: String, images: PreviewImages? = nil) {
        self.accounts = accounts
        self.root = root
        self.defaultsSuite = defaultsSuite
        self.images = images
    }
}

private enum AccountAccess {
    case logins(vault: any AccountSecrets, jev: any JevSecrets, client: (AccountLogin) -> any MailProviderClient)
    case preview([PreviewAccount])
}

@Observable
final class AccountCenter {
    private let access: AccountAccess
    private let root: URL
    let defaults: UserDefaults
    private let classifier: (any FocusClassifier)?
    private let images: ImageSupport
    private var samples: Workspace?
    private(set) var connected: [MailSpace: Workspace] = [:]
    private(set) var current: Workspace?
    private(set) var loading = false
    var unavailable: Set<MailProvider> = []
    var presented = false {
        didSet {
            guard !presented else { return }
            section = .accounts
            focusSetup = nil
            requestedSending = nil
        }
    }
    var focusSetup: FocusSetup?
    var section = SettingsSection.accounts
    private(set) var requestedSending: MailProvider?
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
        jevVault: any JevSecrets = JevVault(), classifier: (any FocusClassifier)? = nil,
        images: ImageSupport = ImageSupport(),
        clientFactory: @escaping (AccountLogin) -> any MailProviderClient = { $0.client() }
    ) {
        access = .logins(vault: vault, jev: jevVault, client: clientFactory)
        self.defaults = defaults
        self.root = root
        self.classifier = classifier
        self.images = images
    }

    init(preview: MailPreview) {
        guard !preview.defaultsSuite.isEmpty, let defaults = UserDefaults(suiteName: preview.defaultsSuite) else {
            preconditionFailure("A preview requires its own defaults suite.")
        }
        access = .preview(preview.accounts)
        self.defaults = defaults
        root = preview.root.appending(path: "Accounts")
        classifier = nil
        images = ImageSupport(preview: preview.images)
    }

    var isPreview: Bool {
        if case .preview = access { return true }
        return false
    }

    var providers: [MailProvider] {
        guard case .preview(let accounts) = access else { return MailProvider.allCases }
        return MailProvider.allCases.filter { provider in
            accounts.contains { $0.identity.provider == provider }
        }
    }

    private func enabledKey(_ provider: MailProvider) -> String { "connected." + provider.rawValue }

    func open(sampleFile: DraftFile) async {
        guard !loading, current == nil else { return }
        loading = true
        defer { loading = false }
        let sample = await Workspace.local(file: sampleFile, privacy: MailPrivacy(support: images))
        samples = sample
        sample.accounts = self
        for provider in providers {
            do {
                switch access {
                case .preview:
                    try await connectSynthetic(provider)
                case .logins(let vault, _, _):
                    guard defaults.bool(forKey: enabledKey(provider)) else { continue }
                    guard let login = try await vault.load(provider) else { throw AccountError.keychain }
                    try await install(login, connect: false)
                }
            } catch {
                if !isPreview { unavailable.insert(provider) }
                problem = Self.describe(error)
                presented = true
            }
        }
        select(connected[.work] ?? connected[.personal] ?? sample)
    }

    func connectGoogle(clientFile: URL) async throws {
        guard !isPreview else { throw AccountError.unavailable }
        let credentials = try await GoogleSignIn.connect(clientFile: clientFile)
        try await install(.google(credentials), connect: true)
    }

    func connectSynthetic(_ provider: MailProvider) async throws {
        guard case .preview(let accounts) = access,
            let account = accounts.first(where: { $0.identity.provider == provider }),
            !(account.client is GmailClient), !(account.client is ICloudClient)
        else { throw AccountError.unavailable }
        try await install(account.identity, connect: true, client: account.client, login: nil)
    }

    func install(_ login: AccountLogin, connect: Bool, client: (any MailProviderClient)? = nil) async throws {
        guard case .logins(_, _, let factory) = access else { throw AccountError.unavailable }
        try await install(login.identity, connect: connect, client: client ?? factory(login), login: login)
    }

    private func install(
        _ identity: MailIdentity, connect: Bool, client: @autoclosure () -> any MailProviderClient, login: AccountLogin?
    ) async throws {
        guard connected[identity.space] == nil else { throw AccountError.unavailable }
        let folder = identity.directory(under: root)
        let store = ConnectedStore(identity: identity, client: client(), folder: folder)
        let savedAlias = !isPreview && identity.provider == .iCloud ? defaults.string(forKey: aliasKey(identity)) : nil
        let alias = try identity.normalizedAlias(savedAlias ?? "")
        let prepared = try await ConnectedMailbox.prepare(
            identity, store: store, folder: folder, connect: connect, alias: alias)
        try Task.checkCancellation()
        let mailbox = ConnectedMailbox(identity: identity, store: store, allowsSending: !isPreview)
        mailbox.alias = alias
        var review: JevReview?
        if case .logins(let vault, let jevVault, _) = access {
            let settings = JevSettings(identity: identity, defaults: defaults, vault: jevVault)
            review = JevReview(settings: settings, classifier: classifier)
            if connect, let login {
                if settings.enabledSince != nil { try await settings.disable() }
                try await vault.store(login)
                defaults.set(true, forKey: enabledKey(identity.provider))
            }
            defaults.set(settings.account, forKey: jevAccountKey(identity.provider))
        }
        let privacy = privacy(
            for: folder.lastPathComponent, recipients: [identity.address, alias].compactMap(\.self))
        let workspace = Workspace(prepared, connection: mailbox, jev: review, privacy: privacy)
        privacy.start()
        if connect { privacy.received(workspace.receivedThreads) }
        if connect {
            mailbox.lastChecked = .now
            mailbox.nextCheck = Date.now.addingTimeInterval(180)
        }
        workspace.accounts = self
        connected[identity.space] = workspace
        if connect && !loading { select(workspace) }
    }

    private func privacy(for account: String, recipients: [String] = []) -> MailPrivacy {
        let folder = root.appending(components: account, "images", directoryHint: .isDirectory)
        return MailPrivacy(
            support: images, storage: MailPrivacy.Storage(defaults: defaults, account: account, folder: folder),
            recipients: recipients)
    }

    private func jevAccountKey(_ provider: MailProvider) -> String { "jev.account." + provider.rawValue }

    private func aliasKey(_ identity: MailIdentity) -> String {
        "sender." + identity.directory(under: root).lastPathComponent
    }

    func setAlias(_ input: String, for workspace: Workspace) throws {
        guard !isPreview, let mailbox = workspace.connection, mailbox.identity.provider == .iCloud,
            connected[mailbox.identity.space] === workspace, !mailbox.disconnected, mailbox.sending == nil,
            !workspace.session.outbox.contains(where: { $0.state == .queued })
        else { throw AccountError.unavailable }
        let alias = try mailbox.identity.normalizedAlias(input)
        mailbox.sendingEnabled = false
        defaults.set(alias, forKey: aliasKey(mailbox.identity))
        mailbox.alias = alias
        workspace.privacy.recognize([mailbox.identity.address, alias].compactMap(\.self))
    }

    func forgetUnavailable(_ provider: MailProvider) async throws {
        guard case .logins(let vault, let jevVault, _) = access,
            unavailable.contains(provider), connected[provider.space] == nil
        else { return }
        let account = defaults.string(forKey: jevAccountKey(provider))
        let saved = account.map { privacy(for: $0) }
        if let account {
            let settings = JevSettings(account: account, defaults: defaults, vault: jevVault)
            if settings.enabledSince != nil || settings.mayHoldKey { try await settings.disable() }
            try await saved?.discard()
        }
        try await vault.forget(provider)
        saved?.forget()
        defaults.removeObject(forKey: jevAccountKey(provider))
        defaults.removeObject(forKey: enabledKey(provider))
        unavailable.remove(provider)
    }

    func disconnect(_ workspace: Workspace) async throws {
        guard let connection = workspace.connection, connected[connection.identity.space] === workspace,
            connection.sending == nil,
            workspace.session.outbox.allSatisfy({ $0.state != .queued })
        else { throw AccountError.unavailable }
        let identity = connection.identity
        connection.disconnected = true
        workspace.privacy.leave()
        workspace.jev?.reset()
        connection.refreshTask?.cancel()
        do {
            if let settings = workspace.jevSettings, settings.enabledSince != nil || settings.mayHoldKey {
                try await settings.disable()
            }
            await connection.refreshTask?.value
            await workspace.library.finishImportsAndSave()
            guard workspace.library.warning == nil else { throw AccountError.unavailable }
            try await workspace.privacy.discard()
            if case .logins(let vault, _, _) = access { try await vault.forget(identity.provider) }
            workspace.privacy.forget()
        } catch {
            connection.disconnected = false
            workspace.privacy.stay()
            throw error
        }
        if !isPreview {
            defaults.removeObject(forKey: enabledKey(identity.provider))
            defaults.removeObject(forKey: jevAccountKey(identity.provider))
        }
        connected.removeValue(forKey: identity.space)
        if current === workspace, let next = connected.values.first ?? samples { select(next) }
    }

    func select(_ workspace: Workspace) {
        guard !isPreview || workspaces.contains(where: { $0 === workspace }) else { return }
        workspace.undoDelay = undoDelay
        guard current !== workspace else { return }
        current?.rememberFocus()
        current?.library.save()
        current = workspace
        workspace.returnFocus()
    }

    func show(_ section: SettingsSection) {
        self.section = section
        presented = true
    }

    func showSending(for workspace: Workspace) {
        requestedSending = workspace.connection?.identity.provider
        show(.accounts)
    }

    func finishShowingSending() { requestedSending = nil }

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
        case is ImagePrivacyError: "Couldn’t remove this account’s saved images. Try again."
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
