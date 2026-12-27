import Foundation
import MailCore
import Testing

@testable import MailApp

private actor SyntheticInbox: MailProviderClient {
    private(set) var reads = 0

    func inbox(limit _: Int) -> [RemoteMessage] {
        reads += 1
        let raw = "From: Alex <alex@example.com>\r\nSubject: Preview \(reads)\r\n\r\nSynthetic mail"
        return [RemoteMessage(id: "preview", raw: Data(raw.utf8), unread: true)]
    }

    func submit(_: OutgoingMail) {
        Issue.record("Preview mail must never be submitted.")
    }
}

private actor InMemoryLogins: AccountSecrets {
    var login: AccountLogin?
    func load(_: MailProvider) -> AccountLogin? { login }
    func store(_ login: AccountLogin) { self.login = login }
    func forget(_: MailProvider) { login = nil }
}

@MainActor
struct PreviewTests {
    private let root = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
    private let suite = UUID().uuidString
    private let work = MailIdentity(provider: .gmail, address: "work@preview.example")
    private let personal = MailIdentity(provider: .iCloud, address: "home@preview.example")
    private let first = SyntheticInbox()
    private let second = SyntheticInbox()

    private func withPreview(
        _ accounts: [PreviewAccount], test: @MainActor (AccountCenter, UserDefaults) async throws -> Void
    ) async throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        defaults.set(true, forKey: "connected.Gmail")
        defaults.set(20, forKey: "undoSendSeconds")
        let session = MailSession(preview: MailPreview(accounts: accounts, root: root, defaultsSuite: suite))
        await session.open()
        await session.open()
        #expect(session.accounts.defaults.integer(forKey: "undoSendSeconds") == 20)
        #expect(session.accounts.isPreview)
        #expect(!session.accounts.presented)
        #expect(session.accounts.unavailable.isEmpty)
        #expect(session.accounts.problem == nil)
        try await test(session.accounts, defaults)
    }

    @Test func opensBothSyntheticAccountsAndStoresOnlyUnderPreviewRoot() async throws {
        try await withPreview([
            PreviewAccount(identity: personal, client: second),
            PreviewAccount(identity: work, client: first),
        ]) { center, defaults in
            #expect(center.current === center.connected[.work])
            #expect(center.connected.count == 2)
            #expect(await first.reads == 1)
            #expect(await second.reads == 1)
            for identity in [work, personal] {
                let workspace = try #require(center.connected[identity.space])
                #expect(workspace.connection?.identity == identity)
                #expect(workspace.inbox.selected?.subject == "Preview 1")
                #expect(workspace.jevSettings == nil)
                #expect(defaults.string(forKey: "jev.account." + identity.provider.rawValue) == nil)
                let folder = identity.directory(under: root.appending(path: "Accounts"))
                workspace.library.save()
                for name in ["mail.sqlite", "drafts.json", "inbox.json"] {
                    #expect(FileManager.default.fileExists(atPath: folder.appending(path: name).path))
                }
            }
            center.showSamples()
            center.current?.library.save()
            for name in ["sample.sqlite", "sample-drafts.json"] {
                #expect(FileManager.default.fileExists(atPath: root.appending(path: name).path))
            }
        }
    }

    @Test func refusesLoginsUnconfiguredAccountsAndClientOverrides() async throws {
        try await withPreview([PreviewAccount(identity: personal, client: first)]) { center, _ in
            #expect(center.providers == [.iCloud])
            let workspace = try #require(center.current)
            try await center.disconnect(workspace)
            await #expect(throws: AccountError.unavailable) { try await center.connectSynthetic(.gmail) }
            await #expect(throws: AccountError.unavailable) { try await center.connectGoogle(clientFile: root) }
            let unknown = AccountLogin.apple(address: "unknown@preview.example", password: "fixture")
            await #expect(throws: AccountError.unavailable) {
                try await center.install(unknown, connect: true, client: second)
            }
            let known = AccountLogin.apple(address: personal.address, password: "fixture")
            await #expect(throws: AccountError.unavailable) {
                try await center.install(known, connect: true, client: second)
            }
            #expect(center.connected.isEmpty)
            #expect(await second.reads == 0)
        }
    }

    @Test func disconnectAndReconnectReuseTheSyntheticClientAndNeverAllowSending() async throws {
        try await withPreview([PreviewAccount(identity: personal, client: first)]) { center, _ in
            let initial = try #require(center.current)
            initial.run(.reply)
            initial.editor?.draft.body = "Saved in preview"
            try await center.disconnect(initial)
            #expect(initial.connection?.disconnected == true)
            #expect(center.current?.connection == nil)
            try await center.connectSynthetic(.iCloud)
            let workspace = try #require(center.current)
            let mailbox = try #require(workspace.connection)
            #expect(workspace !== initial)
            #expect(mailbox.identity == personal)
            #expect(workspace.inbox.selected?.subject == "Preview 2")
            #expect(workspace.drafts.first?.draft.body == "Saved in preview")
            #expect(workspace.jevSettings == nil)
            #expect(throws: AccountError.unavailable) { try center.setAlias("alias@preview.example", for: workspace) }
            mailbox.sendingEnabled = true
            #expect(!mailbox.sendingEnabled)
            workspace.run(.reply)
            #expect(!workspace.canSendDraft)
            workspace.send()
            #expect(workspace.session.outbox.isEmpty)
        }
    }

    @Test func installedAppKeepsSampleFilesOutOfApplications() {
        let installed = URL(filePath: "/Applications/Delight.app")
        #expect(Launch.localDirectory(bundle: installed, root: "/checkout/.local").path == "/checkout/.local")
        let local = URL(filePath: "/checkout/.local/Focus Lab.app")
        #expect(Launch.localDirectory(bundle: local, root: nil).path == "/checkout/.local")
    }

    @Test func defaultSessionAndLoginFactoryRetainNormalBehavior() async throws {
        let session = MailSession()
        #expect(session.draftURL == Launch.localDirectory.appending(path: "sample-drafts.json"))
        #expect(session.accounts.defaults === UserDefaults.standard)
        #expect(!session.accounts.isPreview)
        #expect(session.accounts.providers == MailProvider.allCases)

        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let vault = InMemoryLogins()
        let center = AccountCenter(vault: vault, defaults: defaults, root: root) { login in
            #expect(login.identity == personal)
            return first
        }
        let login = AccountLogin.apple(address: personal.address, password: "fixture")
        try await center.install(login, connect: true)
        let workspace = try #require(center.current)
        #expect(await first.reads == 1)
        #expect(await vault.login?.identity == personal)
        #expect(workspace.jevSettings != nil)
        workspace.connection?.sendingEnabled = true
        #expect(workspace.sendingAllowed)
        try await center.disconnect(workspace)
        try await center.install(login, connect: true, client: second)
        #expect(await first.reads == 1)
        #expect(await second.reads == 1)
    }
}
