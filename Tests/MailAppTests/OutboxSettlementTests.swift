import Foundation
import MailCore
import Testing

@testable import MailApp

private actor ReplyProvider: MailProviderClient {
    private var version = 1

    func advance() { version += 1 }

    func inbox(limit _: Int) -> [RemoteMessage] {
        (1...version).reversed().map { index in
            let raw = "From: them@example.org\nTo: me@example.org\nSubject: Plans\n\nNote \(index)"
            return RemoteMessage(
                id: String(index), threadID: "plans", raw: Data(raw.utf8), unread: true,
                date: Date(timeIntervalSince1970: TimeInterval(index)))
        }
    }

    func submit(_: OutgoingMail) throws { throw ProviderError.refused }
}

@MainActor
struct OutboxSettlementTests {
    private let identity = MailIdentity(provider: .iCloud, address: "me@example.org")
    private let client = ReplyProvider()
    private let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)

    private func open(connect: Bool) async throws -> Workspace {
        let store = ConnectedStore(identity: identity, client: client, folder: folder)
        let prepared = try await ConnectedMailbox.prepare(identity, store: store, folder: folder, connect: connect)
        let connection = ConnectedMailbox(identity: identity, store: store)
        connection.nextCheck = .distantFuture
        connection.sendingEnabled = true
        return Workspace(prepared, connection: connection)
    }

    private func withWorkspace(_ body: (Workspace, ConnectedMailbox) async throws -> Void) async throws {
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let workspace = try await open(connect: true)
        try await body(workspace, try #require(workspace.connection))
    }

    private func deferReply(_ workspace: Workspace, _ connection: ConnectedMailbox) async throws {
        workspace.run(.reply)
        workspace.editor?.draft.body = "Thanks"
        await client.advance()
        workspace.refreshMail()
        await connection.refreshTask?.value
        try #require(connection.pendingMail != nil)
        workspace.send()
        try #require(workspace.session.outbox.count == 1)
    }

    private func focused(_ workspace: Workspace) -> [String] {
        workspace.session.mail.inbox.threads.flatMap { thread in
            thread.messages.filter { workspace.session.mail.isInFocus(thread: thread.id, message: $0.id) }
                .compactMap(\.remoteID)
        }
    }

    @Test func deferredReplySurvivesSendAndUndoSendRestoresTheOriginal() async throws {
        try await withWorkspace { workspace, connection in
            try await deferReply(workspace, connection)
            workspace.checkConnection(now: .distantPast)
            #expect(focused(workspace) == ["2"])
            #expect(workspace.session.notice?.undoFiling == false)
            #expect(workspace.session.notice?.delivery == workspace.session.outbox.first?.id)
            workspace.run(.undoSend)
            #expect(workspace.editor?.draft.body == "Thanks")
            #expect(focused(workspace) == ["1", "2"])
        }
    }

    @Test func deferredReplySurvivesQuittingBeforeItIsShown() async throws {
        try await withWorkspace { workspace, connection in
            try await deferReply(workspace, connection)
            let resumed = try await open(connect: false)
            #expect(focused(resumed) == ["2"])
            let item = try #require(resumed.session.outbox.first)
            resumed.submit(item)
            await resumed.connection?.deliveryTask?.value
            #expect(resumed.session.outbox.first?.state == .failed)
            #expect(focused(resumed) == ["1", "2"])
        }
    }

    @Test func settlingFromThePaletteDropsAnUndoThatNoLongerApplies() async throws {
        try await withWorkspace { workspace, connection in
            workspace.showPalette()
            await client.advance()
            workspace.refreshMail()
            await connection.refreshTask?.value
            workspace.run(.settle)
            #expect(workspace.session.notice?.undoFiling == true)
            workspace.checkConnection(now: .distantPast)
            #expect(focused(workspace) == ["2"])
            #expect(workspace.session.notice == nil)
            #expect(!workspace.enabled(.undo))
        }
    }

    @Test func addingASettledReplyToFocusThenUndoingBothChangesWorks() throws {
        let database = try MailDatabase()
        let workspace = Workspace(database: database)
        let source = try #require(workspace.inbox.selected)
        workspace.run(.reply)
        workspace.editor?.draft.body = "Proofs"
        workspace.send()
        workspace.choose(.settled)
        try #require(workspace.inbox.selected == source)
        workspace.run(.toggleFocus)
        #expect(workspace.session.notice?.isError == false)
        #expect(workspace.session.mail.location(source.id) == .inbox)
        workspace.run(.undo)
        #expect(workspace.session.notice?.isError != true)
        #expect(workspace.session.mail.location(source.id) == .settled)
        workspace.run(.undoSend)
        #expect(workspace.editor?.draft.body == "Proofs")
        #expect(workspace.session.mail.location(source.id) == .inbox)
        #expect(Workspace(database: database).session.mail.isInFocus(thread: source.id, message: source.latest.id))
    }
}
