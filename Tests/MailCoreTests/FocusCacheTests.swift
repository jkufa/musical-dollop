import Foundation
import Testing

@testable import MailCore

struct FocusCacheTests {
    private struct Page: MailProviderClient {
        let messages: [RemoteMessage]
        func inbox(limit _: Int) -> [RemoteMessage] { messages }
        func submit(_: OutgoingMail) throws { throw ProviderError.offline }
    }

    private func email(_ id: String, time: TimeInterval, group: String = "group") -> RemoteMessage {
        let raw = "From: \(id)@example.org\nTo: me@example.org\nSubject: Plans\n\nBody of \(id)"
        return RemoteMessage(
            id: id, threadID: group, raw: Data(raw.utf8), unread: true, date: Date(timeIntervalSince1970: time))
    }

    @Test func focusChoicesSurvivePartialPagesAndDoNotBlockRefreshOnCorruption() async throws {
        let root = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let identity = MailIdentity(provider: .iCloud, address: "me@example.org")
        let database = try MailDatabase(url: root.appending(path: "mail.sqlite"))
        defer { do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) } }
        func refresh(_ messages: [RemoteMessage]) async throws -> AccountMail {
            let store = ConnectedStore(identity: identity, client: Page(messages: messages), folder: root)
            let page = try await store.refresh(keeping: [])
            return try #require(page)
        }
        let latest = email("update", time: 2)
        var mail = try await refresh([latest, email("review", time: 1)])
        let original = try #require(mail.inbox.selected)
        mail.correctFocus(thread: original.id, message: original.latest.id, include: false)
        mail.categorize(thread: original.id, as: "Projects")
        try mail.saveFocus(thread: original.id, to: database)
        var partial = try await refresh([latest])
        try partial.restoreFocus(from: database)
        let kept = try #require(partial.inbox.selected)
        #expect(kept.messages.count == 2)
        #expect(partial.focusRow(for: kept).message.remoteID == "review")
        #expect(partial.focusRow(for: kept).category == "Projects")
        try database.put("unsupported", in: identity.space, category: "focus", key: "50")
        let other = email("other", time: 3, group: "two")
        var newer = try await refresh([other])
        #expect(throws: MailStoreError.malformed) { try newer.restoreFocus(from: database) }
        #expect(newer.inbox.selected?.latest.remoteID == "other")
        #expect(newer.inbox.threads.count == 2)
        newer.chooseCategory("Projects")
        #expect(newer.inbox.selected?.id == original.id)
    }

    @Test func filtersAndBlockedSendersKeepEarlierMatchingMessagesVisible() throws {
        let user = "me@example.org"
        let messages = [email("update", time: 2), email("review", time: 1)]
        let threads = WireMail.threads(messages, account: user)
        let thread = try #require(threads.first)
        var mail = AccountMail(space: .work, threads: threads)
        mail.apply([], rules: [SenderRule(address: thread.latest.address, kind: .block)])
        for folder in [Mailbox.inbox, .unread, .conversations] {
            mail.choose(folder)
            #expect(mail.inbox.selected == thread)
            #expect(mail.focusRow(for: thread).message.remoteID == "review")
        }
        mail.choose(.allMail)
        #expect(mail.focusRow(for: thread).message.remoteID == "update")
        #expect(!mail.focusRow(for: thread).inFocus)
        mail.applyReminders([Reminder(thread, kind: .snooze, due: .distantFuture)])
        mail.choose(.inbox)
        mail.reveal(thread.id)
        #expect(mail.mailbox == .allMail)
        #expect(mail.inbox.selected == thread)
    }
}
