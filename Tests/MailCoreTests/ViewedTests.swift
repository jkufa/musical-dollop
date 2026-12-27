import Foundation
import Testing

@testable import MailCore

struct ViewedTests {
    private func message(
        _ id: Int, outgoing: Bool? = nil, authored: Bool? = nil, remoteID: String? = nil, messageID: String? = nil,
        time: Int? = nil
    ) -> MailMessage {
        MailMessage(
            id: id, sender: "Alex", address: "alex@example.com", timestamp: "", body: .plain("Note \(id)"),
            remoteID: remoteID, internetMessageID: messageID,
            order: MailOrder(date: Date(timeIntervalSince1970: TimeInterval(time ?? id)), position: 0),
            outgoing: outgoing, authored: authored)
    }

    private func thread(_ id: Int, _ messages: [MailMessage], unread: Bool = true) throws -> MailThread {
        let latest = try #require(messages.last)
        return MailThread(
            id: id, subject: "Plans", preview: "", unread: unread, earlier: messages.dropLast(), latest: latest)
    }

    private func account(_ threads: [MailThread]) -> AccountMail {
        AccountMail(space: .work, threads: threads, samplesAllowed: false)
    }

    @Test func openingClearsOnlyTheSelectedConversation() throws {
        let first = try thread(1, [message(11)])
        let second = try thread(2, [message(10)])
        var mail = account([first, second])
        mail.markViewed()
        #expect(!mail.isUnread(first))
        #expect(mail.isUnread(second))
        let read = try thread(3, [message(30)], unread: false)
        #expect(!mail.isUnread(read))
    }

    @Test func onlyMailFromSomeoneElseBringsTheDotBack() throws {
        var mail = account([try thread(1, [message(1), message(2)])])
        mail.markViewed()
        let answered = try thread(1, [message(1), message(2), message(3, outgoing: true), message(4, authored: true)])
        mail.updateInbox(from: account([answered]))
        #expect(!mail.isUnread(answered))
        let replied = try thread(1, answered.messages + [message(5)])
        mail.updateInbox(from: account([replied]))
        #expect(mail.isUnread(replied))
        mail.markViewed()
        #expect(!mail.isUnread(replied))
        let shortened = try thread(1, [message(5)])
        #expect(!mail.isUnread(shortened))
        #expect(!mail.isUnread(replied))
    }

    @Test func openedMailSurvivesRestartInItsOwnSpace() throws {
        let database = try MailDatabase()
        let first = try thread(1, [message(1)])
        var mail = account([first])
        mail.markViewed()
        try mail.saveViewed(to: database)
        #expect(!mail.hasUnsavedViews)
        var reopened = account([first])
        try reopened.restoreViewed(from: database)
        #expect(!reopened.isUnread(first))
        var personal = AccountMail(space: .personal, threads: [first], samplesAllowed: false)
        try personal.restoreViewed(from: database)
        #expect(personal.isUnread(first))
    }

    @Test func unreadKeepsOpenedMailUntilYouLeave() throws {
        let threads = try [3, 2, 1].map { try thread($0, [message($0)]) }
        var mail = account(threads)
        mail.choose(.unread)
        mail.markViewed()
        mail.move(by: 1)
        mail.markViewed()
        #expect(mail.inbox.threads.map(\.id) == [3, 2, 1])
        mail.updateInbox(from: account(threads))
        #expect(mail.inbox.threads.map(\.id) == [3, 2, 1])
        mail.choose(.inbox)
        #expect(mail.inbox.threads.count == 3)
        mail.choose(.unread)
        #expect(mail.inbox.threads.map(\.id) == [1])
    }

    @Test func undoReturnsAnOpenedConversationToUnread() throws {
        var mail = account(try [2, 1].map { try thread($0, [message($0)]) })
        mail.choose(.unread)
        mail.markViewed()
        mail.file(in: .settled)
        #expect(mail.inbox.threads.map(\.id) == [1])
        mail.choose(.settled)
        mail.undo()
        #expect(mail.mailbox == .unread)
        #expect(mail.inbox.selected?.id == 2)
    }

    @Test func olderMailFillingInIsNotANewReply() throws {
        var mail = account([try thread(1, [message(5), message(6)])])
        mail.markViewed()
        let backfilled = try thread(1, [message(4), message(5)])
        #expect(!mail.isUnread(backfilled))
        let replied = try thread(1, [message(4), message(5), message(7)])
        #expect(mail.isUnread(replied))
    }

    @Test func renumberedICloudMailStaysOpened() throws {
        let original = try thread(1, [message(1, remoteID: "10:7", messageID: "<a@example.com>", time: 50)])
        var mail = account([original])
        mail.markViewed()
        let database = try MailDatabase()
        try mail.saveViewed(to: database)
        let renumbered = message(2, remoteID: "11:3", messageID: "<a@example.com>", time: 50)
        let same = try thread(1, [renumbered])
        var reopened = account([same])
        try reopened.restoreViewed(from: database)
        #expect(!reopened.isUnread(same))
        let reply = message(3, remoteID: "11:4", messageID: "<b@example.com>", time: 40)
        let replied = try thread(1, [renumbered, reply])
        #expect(reopened.isUnread(replied))
    }

    private func remote(
        _ id: String, minute: Int, references: String? = nil, thread: String? = nil, unread: Bool = true
    ) -> RemoteMessage {
        let raw =
            "From: Alex <alex@example.com>\r\nTo: me@example.com\r\nSubject: Plans\r\n"
            + "Message-ID: <\(id)@example.com>\r\n"
            + (references.map { "References: <\($0)@example.com>\r\n" } ?? "") + "\r\nNote"
        return RemoteMessage(
            id: "10:\(minute)", threadID: thread, raw: Data(raw.utf8), unread: unread,
            date: Date(timeIntervalSince1970: TimeInterval(minute)))
    }

    private func conversation(_ messages: [RemoteMessage]) throws -> MailThread {
        let threads = WireMail.threads(messages, account: "me@example.com")
        try #require(threads.count == 1)
        return threads[0]
    }

    @Test func aReplyReadElsewhereKeepsTheConversationOpened() throws {
        let first = remote("a", minute: 1, thread: "plans")
        var mail = account([try conversation([first])])
        mail.markViewed()
        let answered = try conversation([first, remote("b", minute: 2, thread: "plans", unread: false)])
        #expect(answered.unread)
        #expect(!mail.isUnread(answered))
        let cached = try JSONDecoder().decode(MailThread.self, from: JSONEncoder().encode(answered))
        #expect(!mail.isUnread(cached))
        let replied = try conversation([first, remote("b", minute: 2, thread: "plans")])
        #expect(mail.isUnread(replied))
    }

    @Test func anOlderRootJoiningTheConversationKeepsItOpened() throws {
        let latest = remote("c", minute: 3, references: "b")
        let partial = try conversation([latest])
        var mail = account([partial])
        mail.markViewed()
        let database = try MailDatabase()
        try mail.saveViewed(to: database)
        let parent = remote("b", minute: 2, references: "a")
        let complete = try conversation([latest, parent])
        try #require(complete.id != partial.id)
        var reopened = account([complete])
        try reopened.restoreViewed(from: database)
        #expect(!reopened.isUnread(complete))
        let replied = try conversation([latest, parent, remote("d", minute: 4, references: "c")])
        #expect(reopened.isUnread(replied))
        reopened.updateInbox(from: account([replied]))
        reopened.markViewed()
        #expect(!reopened.isUnread(replied))
    }
}
