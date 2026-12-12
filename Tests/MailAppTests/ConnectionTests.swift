import Foundation
import MailCore
import Testing

@testable import MailApp

private actor FixtureVault: AccountSecrets {
    var saved: AccountLogin?
    func load(_: MailProvider) -> AccountLogin? { saved }
    func store(_ login: AccountLogin) { saved = login }
    func forget(_: MailProvider) { saved = nil }
}

private actor FixtureProvider: MailProviderClient {
    var attempts: [OutgoingMail] = []
    var failure: ProviderError?
    var version = 1

    func advance() { version += 1 }
    func fail(_ error: ProviderError?) { failure = error }

    func inbox(limit: Int) throws -> [RemoteMessage] {
        #expect(limit == 50)
        if let failure { throw failure }
        let raw =
            "From: Alex <alex@example.com>\r\nTo: reader@example.com\r\nSubject: Plans\r\n"
            + "Message-ID: <message-\(version)@example.com>\r\nContent-Type: text/plain\r\n\r\nNote \(version)"
        return [RemoteMessage(id: String(version), threadID: "plans", raw: Data(raw.utf8), unread: true)]
    }

    func submit(_ mail: OutgoingMail) throws {
        attempts.append(mail)
        if let failure { throw failure }
    }
}

@MainActor
struct ConnectionTests {
    private let vault = FixtureVault()
    private let client = FixtureProvider()
    private let login = AccountLogin.apple(address: "reader@example.com", password: "fixture")
    private let root = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)

    private func withWorkspace(_ body: (AccountCenter, Workspace, ConnectedMailbox) async throws -> Void) async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: name)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let center = AccountCenter(vault: vault, defaults: defaults, root: root)
        await center.open(sampleFile: DraftFile(url: root.appending(path: "sample.json")))
        try await center.install(login, connect: true, client: client)
        let workspace = try #require(center.current)
        let mailbox = try #require(workspace.connection)
        try await body(center, workspace, mailbox)
    }

    @Test func connectedMailRequiresExplicitEnableAndRespectsUndo() async throws {
        try await withWorkspace { center, workspace, mailbox in
            #expect(workspace.space == .personal)
            #expect(workspace.sender == "reader@example.com")
            #expect(workspace.inbox.selected?.subject == "Plans")
            #expect(!workspace.enabled(.samples))
            #expect(await vault.saved?.identity == login.identity)
            workspace.run(.reply)
            workspace.editor?.draft.body = "Yes"
            workspace.send()
            #expect(workspace.session.outbox.isEmpty)
            mailbox.sendingEnabled = true
            workspace.send()
            let queued = try #require(workspace.session.outbox.first)
            workspace.process(now: queued.due.addingTimeInterval(-1))
            workspace.run(.undoSend)
            #expect(workspace.editor?.draft.body == "Yes")
            workspace.process(now: queued.due)
            #expect(await client.attempts.isEmpty)
            workspace.send()
            let next = try #require(workspace.session.outbox.first)
            center.showSamples()
            #expect(center.current?.connection == nil)
            center.process(now: next.due)
            await mailbox.deliveryTask?.value
            #expect(workspace.session.outbox.isEmpty)
            #expect(await client.attempts.map(\.from) == [workspace.sender])
            #expect(try workspace.database?.received(in: .personal).count == 1)
            #expect(try center.current?.database?.received(in: .personal).isEmpty == true)
            center.switchAccount(to: .personal)
            #expect(center.current === workspace)
            try await center.disconnect(workspace)
            #expect(await vault.saved == nil)
            #expect(center.current?.connection == nil)
        }
    }

    @Test func switchingConnectedAccountsIsolatesDraftsAndDelivery() async throws {
        try await withWorkspace { center, personal, mailbox in
            personal.run(.reply)
            personal.editor?.draft.body = "Personal"
            let workClient = FixtureProvider()
            let fixture = """
                {"address":"work@example.com","client":{"client_id":"example","client_secret":"fixture"},
                "refreshToken":"fixture"}
                """
            let credentials = try JSONDecoder().decode(GmailCredentials.self, from: Data(fixture.utf8))
            try await center.install(.google(credentials), connect: true, client: workClient)
            let work = try #require(center.current)
            #expect(work.space == .work)
            #expect(work.drafts.isEmpty)
            #expect(!work.enabled(.samples))
            #expect(work.inbox.selected?.id != personal.inbox.selected?.id)
            work.connection?.sendingEnabled = true
            work.run(.reply)
            work.editor?.draft.body = "Work"
            work.send()
            let item = try #require(work.session.outbox.first)
            work.run(.space(.personal))
            #expect(center.current === personal)
            #expect(!mailbox.sendingEnabled)
            #expect(personal.editor?.draft.body == "Personal")
            center.process(now: item.due)
            await work.connection?.deliveryTask?.value
            #expect(await client.attempts.isEmpty)
            #expect(await workClient.attempts.first?.from == "work@example.com")
            #expect(await workClient.attempts.first?.threadID == "plans")
        }
    }

    @Test func restartPausesQueuedMailAndCrashAfterClaimPreventsRedelivery() async throws {
        try await withWorkspace { _, workspace, mailbox in
            mailbox.sendingEnabled = true
            workspace.run(.reply)
            workspace.editor?.draft.body = "Yes"
            workspace.send()
            let item = try #require(workspace.session.outbox.first)
            let folder = login.identity.directory(under: root)
            @MainActor func restored() async throws -> Workspace {
                let store = ConnectedStore(identity: login.identity, client: client, folder: folder)
                let prepared = try await ConnectedMailbox.prepare(
                    login.identity, store: store, folder: folder, connect: false)
                let connection = ConnectedMailbox(identity: login.identity, store: store)
                connection.nextCheck = .distantFuture
                return Workspace(prepared, connection: connection)
            }
            let first = try await restored()
            first.process(now: item.due)
            #expect(!first.sendingAllowed)
            #expect(first.session.outbox.first == item)
            let database = try #require(first.database)
            _ = try database.claim(item, in: .personal)
            let second = try await restored()
            second.connection?.sendingEnabled = true
            second.process(now: item.due)
            #expect(second.session.outbox.first?.state == .uncertain)
            #expect(await client.attempts.isEmpty)
            #expect(try database.received(in: .personal).isEmpty)
        }
    }

    @Test func refreshReopensSettledMailOnlyForNewMessagesAndSurvivesOffline() async throws {
        try await withWorkspace { center, workspace, mailbox in
            workspace.run(.settle)
            workspace.refreshMail()
            await mailbox.refreshTask?.value
            #expect(workspace.inbox.selected == nil)
            await client.advance()
            workspace.refreshMail()
            await mailbox.refreshTask?.value
            #expect(workspace.inbox.selected?.latest.remoteID == "2")
            #expect(!workspace.enabled(.undo))
            await client.fail(.offline)
            workspace.refreshMail()
            await mailbox.refreshTask?.value
            #expect(mailbox.problem != nil)
            try await center.disconnect(workspace)
            try await center.install(login, connect: false, client: client)
            #expect(center.connected[.personal]?.inbox.selected?.latest.remoteID == "2")
            #expect(center.connected[.personal]?.sendingAllowed == false)
        }
    }

    @Test(arguments: [ProviderError.uncertain, .refused])
    func realFailuresNeverBecomeSimulatedReceipts(_ error: ProviderError) async throws {
        try await withWorkspace { _, workspace, mailbox in
            mailbox.sendingEnabled = true
            workspace.run(.reply)
            workspace.editor?.draft.body = "Yes"
            workspace.send()
            let item = try #require(workspace.session.outbox.first)
            await client.fail(error)
            workspace.process(now: item.due)
            await mailbox.deliveryTask?.value
            let remaining = try #require(workspace.session.outbox.first)
            let expected: Delivery.State = error == .refused ? .failed : .uncertain
            #expect(remaining.state == expected)
            let database = try #require(workspace.database)
            #expect(try database.pending(in: .personal).first?.state == expected)
            #expect(try database.received(in: .personal).isEmpty)
            await client.fail(nil)
            if error == .uncertain {
                workspace.retry(remaining)
                #expect(throws: MailStoreError.self) { try database.claim(item, in: .personal) }
            } else {
                #expect(workspace.inbox.selected?.subject == "Plans")
                workspace.recall(remaining)
                #expect(workspace.editor?.draft.body == "Yes")
            }
            workspace.process(now: item.due)
            await mailbox.deliveryTask?.value
            #expect(await client.attempts.count == 1)
        }
    }
}
