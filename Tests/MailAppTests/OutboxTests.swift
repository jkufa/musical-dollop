import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct OutboxTests {
    @Test func recallRecoversAcrossRestartAndUndoFilingLeavesDeliveryAlone() throws {
        let database = try MailDatabase()
        let workspace = Workspace(database: database)
        let source = try #require(workspace.inbox.selected)
        workspace.run(.replyAll)
        workspace.editor?.draft.body = "Proofs"
        let draft = try #require(workspace.editor?.draft)
        workspace.send()
        let item = try #require(workspace.session.outbox.first)
        #expect(workspace.inbox.selected != source)
        _ = try database.recall(item, in: .work)
        let resumed = Workspace(database: database)
        #expect(resumed.reply?.draft == draft)
        #expect(resumed.inbox.selected == source)
        resumed.run(.reply)
        resumed.send()
        resumed.run(.undo)
        #expect(resumed.inbox.selected == source)
        resumed.process(now: .distantFuture)
        #expect(try database.received(in: .work) == [draft])
        #expect(resumed.session.outbox.isEmpty)
        #expect(Workspace(database: database).inbox.selected == source)
    }

    @Test func senderRulesAreReversibleAndScoped() throws {
        let database = try MailDatabase()
        let workspace = Workspace(database: database)
        workspace.select(2)
        let source = try #require(workspace.inbox.selected)
        let rule = SenderRule(address: source.latest.address, kind: .block)
        workspace.updateRule(rule, enabled: true)
        let resumed = Workspace(database: database)
        #expect(!resumed.inbox.threads.contains(source))
        #expect(try database.rules(in: .personal).isEmpty)
        resumed.updateRule(rule, enabled: false)
        #expect(resumed.inbox.threads.contains(source))
    }
}
