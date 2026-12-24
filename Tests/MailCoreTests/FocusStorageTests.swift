import Foundation
import Testing

@testable import MailCore

struct FocusStorageTests {
    @Test func unreadableChoiceLeavesOtherThreadsIntactAndCannotBeOverwritten() throws {
        let database = try MailDatabase()
        let threads = SampleMail.work()
        var original = AccountMail(space: .work, threads: threads)
        original.categorize(thread: 1, as: "Projects")
        try original.saveFocus(thread: 1, to: database)
        try database.put("future format", in: .work, category: "focus", key: "2")
        var mail = AccountMail(space: .work, threads: threads)
        #expect(throws: MailStoreError.malformed) { try mail.restoreFocus(from: database) }
        #expect(mail.focusRow(for: threads[0]).category == "Projects")
        #expect(mail.focusRow(for: threads[1]).inFocus)
        #expect(try database.focusThreadIDs(in: .work) == [1, 2])
        mail.categorize(thread: 2, as: "Jobs")
        #expect(throws: DecodingError.self) { try mail.saveFocus(thread: 2, to: database) }
        let saved = try database.records(String.self, in: .work, category: "focus", key: "2")
        #expect(saved == ["future format"])
    }

    @Test func categoryEditsMergeWithIndependentFocusCorrectionsEvenOnUndo() throws {
        let database = try MailDatabase()
        let threads = SampleMail.work()
        let thread = try #require(threads.first)
        var labels = AccountMail(space: .work, threads: threads)
        var decisions = labels
        decisions.correctFocus(thread: thread.id, message: thread.latest.id, include: false)
        try decisions.saveFocus(thread: thread.id, to: database)
        labels.categorize(thread: thread.id, as: "Jobs")
        try labels.saveFocus(thread: thread.id, to: database)
        try decisions.restoreFocus(from: database)
        #expect(decisions.focusRow(for: thread).category == "Jobs")
        #expect(!decisions.isInFocus(thread: thread.id, message: thread.latest.id))
        try #require(labels.undoFocus() == thread.id)
        try labels.saveFocus(thread: thread.id, to: database)
        try decisions.restoreFocus(from: database)
        #expect(decisions.focusRow(for: thread).category == nil)
        #expect(!decisions.isInFocus(thread: thread.id, message: thread.latest.id))
    }

    @Test func manualCategoriesSavedBeforeMessageSnapshotsCanStillBeRead() throws {
        let raw = #"{"thread":1,"category":{"manual":{"_0":"Jobs"}},"messages":{"13":false}}"#
        let record = try JSONDecoder().decode(MailFocus.self, from: Data(raw.utf8))
        #expect(record.category?.name == "Jobs")
        #expect(record.messages[13] == false)
    }

    @Test func accountAndAliasRepliesDoNotReopenAnExcludedConversation() throws {
        let own = "me@example.org"
        let alias = "team@example.org"
        for sender in [own, alias] {
            let incoming = RemoteMessage(
                id: "invite", threadID: "one", raw: Data("From: them@example.org\nTo: me@example.org\n\nHi".utf8),
                unread: true)
            let sent = RemoteMessage(
                id: "reply", threadID: "one", raw: Data("From: \(sender)\nTo: them@example.org\n\nThanks".utf8),
                unread: false)
            let threads = WireMail.threads([sent, incoming], account: own, alias: alias)
            let thread = try #require(threads.first)
            let invite = try #require(thread.messages.first)
            var mail = AccountMail(space: .work, threads: threads)
            mail.correctFocus(thread: thread.id, message: invite.id, include: false)
            #expect(mail.inbox.threads.isEmpty)
            mail.choose(.allMail)
            #expect(mail.inbox.selected?.latest.remoteID == "reply")
        }
    }
}
