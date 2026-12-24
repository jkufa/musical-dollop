import Foundation
import Testing

@testable import MailCore

struct SettlementTests {
    private struct Page: MailProviderClient {
        let messages: [RemoteMessage]
        func inbox(limit _: Int) -> [RemoteMessage] { messages }
        func submit(_: OutgoingMail) throws { throw ProviderError.offline }
    }

    private let identity = MailIdentity(provider: .iCloud, address: "me@example.org")
    private let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)

    private func email(
        _ id: String, time: TimeInterval?, from sender: String = "them@example.org",
        recipient: String = "me@example.org",
        sent: String? = nil
    ) -> RemoteMessage {
        let header = sent.map { "\nDate: " + $0 } ?? ""
        let raw = "From: \(sender)\nTo: \(recipient)\nSubject: Plans\(header)\n\nBody of \(id)"
        return RemoteMessage(
            id: id, threadID: "plans", raw: Data(raw.utf8), unread: true,
            date: time.map(Date.init(timeIntervalSince1970:)))
    }

    private func account(_ page: [RemoteMessage]) -> AccountMail {
        let threads = WireMail.threads(page, account: identity.address, alias: "alias@example.org")
        return AccountMail(space: identity.space, threads: threads, samplesAllowed: false)
    }

    private func refresh(_ page: [RemoteMessage], alias: String? = nil) async throws -> AccountMail {
        let store = ConnectedStore(identity: identity, client: Page(messages: page), folder: folder)
        let mail = try await store.refresh(keeping: [], alias: alias)
        return try #require(mail)
    }

    private func withDatabase(_ body: (MailDatabase) async throws -> Void) async throws {
        let database = try MailDatabase(url: folder.appending(path: "mail.sqlite"))
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        try await body(database)
    }

    private func focused(_ mail: AccountMail) -> [String] {
        mail.inbox.threads.flatMap { thread in
            thread.messages.filter { mail.isInFocus(thread: thread.id, message: $0.id) }.compactMap(\.remoteID)
        }
    }

    @Test(arguments: [Mailbox.settled, .receipts], [false, true])
    func committedReplyReopensAfterRestartAndRepeatedSync(destination: Mailbox, losingCache: Bool) async throws {
        try await withDatabase { database in
            let first = email("first", time: 1)
            let reply = email("reply", time: 2)
            var shown = try await refresh([first])
            _ = try await refresh([reply, first])
            let id = try #require(shown.inbox.selected?.id)
            shown.file(in: destination)
            try shown.saveLocation(thread: id, to: database)
            if losingCache { try FileManager.default.removeItem(at: folder.appending(path: "inbox.json")) }
            for _ in 1...2 {
                var restarted = try await refresh([reply, first])
                try restarted.restoreFiling(from: database, for: identity)
                #expect(focused(restarted) == ["reply"])
                let thread = try #require(restarted.inbox.selected)
                #expect(restarted.focusRow(for: thread).category == (destination == .receipts ? "Shopping" : nil))
            }
            var next = try await refresh([reply, first])
            try next.restoreFiling(from: database, for: identity)
            next.file(in: .settled)
            try next.saveLocation(thread: id, to: database)
            next = try await refresh([email("third", time: 3), reply, first])
            try next.restoreFiling(from: database, for: identity)
            #expect(focused(next) == ["third"])
        }
    }

    @Test func offlineRestoreReopensFromTheCacheWithoutAnotherSync() async throws {
        try await withDatabase { database in
            let first = email("first", time: 1)
            var shown = try await refresh([first])
            let id = try #require(shown.inbox.selected?.id)
            _ = try await refresh([email("reply", time: 2), first])
            shown.file(in: .settled)
            try shown.saveLocation(thread: id, to: database)
            let store = ConnectedStore(identity: identity, client: Page(messages: []), folder: folder)
            let cached = try await store.cached()
            var mail = AccountMail(space: identity.space, threads: cached, samplesAllowed: false)
            try mail.restoreFiling(from: database, for: identity)
            #expect(focused(mail) == ["reply"])
            #expect(try database.placements(in: identity.space).first == mail.placements[id])
        }
    }

    @Test func replyLeavingTheProviderPageStaysCachedAfterReopening() async throws {
        try await withDatabase { database in
            let first = email("first", time: 1)
            var shown = try await refresh([first])
            let id = try #require(shown.inbox.selected?.id)
            _ = try await refresh([email("reply", time: 2), first])
            shown.file(in: .settled)
            try shown.saveLocation(thread: id, to: database)
            var mail = try await refresh([])
            try mail.restoreFiling(from: database, for: identity)
            #expect(focused(mail) == ["reply"])
            mail = try await refresh([])
            #expect(mail.thread(id) != nil)
        }
    }

    @Test func legacyLocationsUseThePreviousCacheAsTheirSnapshot() async throws {
        try await withDatabase { database in
            let first = email("first", time: 1)
            let id = try #require(try await refresh([first]).inbox.selected?.id)
            let legacy = #"{"thread":\#(id),"destination":"Receipts"}"#
            let placement = try JSONDecoder().decode(Placement.self, from: Data(legacy.utf8))
            try database.save(placement, in: identity.space)
            var mail = try await refresh([email("reply", time: 2), first])
            try mail.restoreFiling(from: database, for: identity)
            #expect(focused(mail) == ["reply"])
            let thread = try #require(mail.inbox.selected)
            #expect(mail.focusRow(for: thread).category == "Shopping")
        }
    }

    @Test func legacyLocationWithoutACacheStaysFiled() async throws {
        try await withDatabase { database in
            let page = [email("reply", time: 2), email("first", time: 1)]
            let id = try #require(account(page).inbox.selected?.id)
            try database.file(id, in: identity.space, destination: .settled)
            _ = try await refresh(page)
            #expect(try database.placement(id, in: identity.space)?.destination == .settled)
            _ = try await refresh([email("newest", time: 3)] + page)
            #expect(try database.placement(id, in: identity.space)?.destination == .inbox)
        }
    }
}

extension SettlementTests {
    private func settled(_ page: [RemoteMessage], in database: MailDatabase) throws -> AccountMail {
        var mail = account(page)
        let id = try #require(mail.inbox.selected?.id)
        mail.file(in: .settled)
        try mail.saveLocation(thread: id, to: database)
        return mail
    }

    @Test func backfilledMailStaysFinishedBeforeAndAfterAReply() throws {
        let database = try MailDatabase()
        let latest = email("latest", time: 5)
        let older = email("older", time: 3)
        var mail = try settled([latest], in: database)
        mail.updateInbox(from: account([latest, older]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(mail.inbox.threads.isEmpty)
        let reply = email("reply", time: 6)
        mail.updateInbox(from: account([reply, latest, older]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["reply"])
        mail.updateInbox(from: account([reply, latest, older, email("oldest", time: 1)]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["reply"])
    }

    @Test(arguments: [5, nil] as [TimeInterval?])
    func sameSecondAndUndatedRepliesStillReopen(time: TimeInterval?) throws {
        let database = try MailDatabase()
        let first = email("first", time: time)
        var mail = try settled([first], in: database)
        mail.updateInbox(from: account([email("reply", time: time), first]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["reply"])
    }

    @Test func serverOrderWinsOverAnIncorrectSenderClock() throws {
        let database = try MailDatabase()
        let first = email("7:20", time: nil, sent: "2 Jan 2026 10:00:00 +0000")
        let skewed = email("7:21", time: nil, sent: "1 Jan 2026 10:00:00 +0000")
        let backfill = email("7:3", time: nil, sent: "3 Jan 2026 10:00:00 +0000")
        var mail = try settled([first], in: database)
        mail.updateInbox(from: account([first, backfill]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(mail.inbox.threads.isEmpty)
        mail.updateInbox(from: account([skewed, first, backfill]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["7:21"])
    }

    @Test(arguments: ["me@example.org", "alias@example.org"])
    func onlyOutgoingMailToOthersStaysOutsideFocus(sender: String) throws {
        let database = try MailDatabase()
        let first = email("first", time: 1)
        var mail = try settled([first], in: database)
        for recipient in ["them@example.org", "me@example.org"] {
            let sent = email("sent-" + recipient, time: 2, from: sender, recipient: recipient)
            mail.updateInbox(from: account([sent, first]))
            try mail.restoreFiling(from: database, for: identity)
            #expect(mail.inbox.threads.isEmpty == (recipient != identity.address))
        }
    }

    @Test func undoRestoresTheExactEarlierLocation() throws {
        let database = try MailDatabase()
        let first = email("first", time: 1)
        let reply = email("reply", time: 2)
        var mail = try settled([first], in: database)
        mail.updateInbox(from: account([reply, first]))
        try mail.restoreFiling(from: database, for: identity)
        let id = try #require(mail.inbox.selected?.id)
        let original = try #require(try database.placement(id, in: identity.space))
        mail.file(in: .settled)
        try mail.saveLocation(thread: id, to: database)
        #expect(try database.placement(id, in: identity.space) != original)
        mail.undo()
        try mail.saveLocation(thread: id, to: database)
        #expect(try database.placement(id, in: identity.space) == original)
        #expect(focused(mail) == ["reply"])
    }

    @Test(arguments: [true, false])
    func recallAndFailureRestoreEarlierFinishedMailEvenAfterAnArrival(failing: Bool) throws {
        let database = try MailDatabase()
        let first = email("first", time: 1)
        let second = email("second", time: 2)
        var mail = try settled([first], in: database)
        mail.updateInbox(from: account([second, first]))
        try mail.restoreFiling(from: database, for: identity)
        let thread = try #require(mail.inbox.selected)
        let original = try #require(try database.placement(thread.id, in: identity.space))
        var draft = Draft(space: identity.space, replyingTo: thread)
        draft.body = "Thanks"
        let item = try database.enqueue(draft, due: .distantPast, settle: true, conversation: thread)
        #expect(try database.pending(in: identity.space) == [item])
        mail.updateInbox(from: account([email("third", time: 3), second, first]))
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["third"])
        if failing {
            _ = try database.claim(item, in: identity.space)
            try database.finishSubmission(item, in: identity.space, accepted: false)
        } else {
            #expect(try database.recall(item, in: identity.space) == draft)
        }
        #expect(try database.placement(thread.id, in: identity.space) == original)
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["second", "third"])
    }

    @Test func recallKeepsALaterMoveAndLegacyDeliveriesStillReturnToTheInbox() throws {
        let database = try MailDatabase()
        let thread = try #require(account([email("first", time: 1)]).inbox.selected)
        var draft = Draft(space: identity.space, replyingTo: thread)
        draft.body = "Thanks"
        #expect(throws: MailStoreError.invalidChange) {
            try database.enqueue(draft, due: .now, settle: true, conversation: SampleMail.work().first)
        }
        #expect(try database.pending(in: identity.space).isEmpty)
        var item = try database.enqueue(draft, due: .now, settle: true, conversation: thread)
        item.previousLocation = nil
        try database.put(item, in: identity.space, category: "outbox", key: item.id.uuidString)
        _ = try database.recall(item, in: identity.space)
        #expect(try database.placement(thread.id, in: identity.space)?.destination == .inbox)
        let again = try database.enqueue(draft, due: .now, settle: true, conversation: thread)
        try database.file(thread.id, in: identity.space, destination: .receipts, conversation: thread)
        _ = try database.recall(again, in: identity.space)
        #expect(try database.placement(thread.id, in: identity.space)?.destination == .receipts)
    }
}

extension SettlementTests {
    @Test func addingOneMessageFromAPartialPageNeverRestoresSettledSiblings() throws {
        let database = try MailDatabase()
        let first = email("first", time: 1)
        let second = email("second", time: 2)
        var mail = try settled([second, first], in: database)
        mail.updateInbox(from: account([second]))
        mail.choose(.allMail)
        let thread = try #require(mail.inbox.selected)
        mail.correctFocus(thread: thread.id, message: thread.latest.id, include: true)
        try mail.saveFocus(thread: thread.id, to: database)
        mail.updateInbox(from: account([second, first]))
        try mail.restoreFiling(from: database, for: identity)
        mail.choose(.inbox)
        #expect(focused(mail) == ["second"])
        let original = try #require(mail.inbox.selected?.messages.first)
        mail.correctFocus(thread: thread.id, message: original.id, include: true)
        try mail.saveFocus(thread: thread.id, to: database)
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["first", "second"])
    }

    @Test func undoAfterAnArrivalKeepsDeliveryOwnershipForRecall() throws {
        let database = try MailDatabase()
        let first = email("first", time: 1)
        var mail = account([first])
        let thread = try #require(mail.inbox.selected)
        var draft = Draft(space: identity.space, replyingTo: thread)
        draft.body = "Thanks"
        let send = try database.enqueue(draft, due: .distantFuture, settle: true, conversation: thread)
        try mail.restoreFiling(from: database, for: identity)
        mail.choose(.allMail)
        mail.correctFocus(thread: thread.id, message: thread.latest.id, include: true)
        try mail.saveFocus(thread: thread.id, to: database)
        mail.updateInbox(from: account([email("reply", time: 2), first]))
        try mail.restoreFiling(from: database, for: identity)
        try #require(mail.undoFocus() == thread.id)
        try mail.saveFocus(thread: thread.id, to: database)
        mail.choose(.inbox)
        #expect(focused(mail) == ["reply"])
        #expect(try database.placement(thread.id, in: identity.space)?.owner == send.id)
        _ = try database.recall(send, in: identity.space)
        try mail.restoreFiling(from: database, for: identity)
        #expect(focused(mail) == ["first", "reply"])
    }

    @Test func aDifferentOwnerInvalidatesStaleUndoEvenInTheSameFolder() throws {
        let database = try MailDatabase()
        var mail = try settled([email("first", time: 1)], in: database)
        let old = mail
        let id = try #require(mail.lastFiled)
        let owner = UUID()
        try database.file(id, in: identity.space, destination: .settled, owner: owner, conversation: mail.thread(id))
        mail.undo()
        #expect(throws: MailStoreError.conflict) { try mail.saveLocation(thread: id, to: database, replacing: old) }
        #expect(try database.placement(id, in: identity.space)?.owner == owner)
        var updated = old
        try updated.restoreFiling(from: database, for: identity)
        #expect(updated.lastFiled == nil)
    }

    @Test func samePageIsRecheckedIfTheUserSettledAnOlderCopy() async throws {
        try await withDatabase { database in
            let first = email("first", time: 1)
            let page = Page(messages: [email("reply", time: 2), first])
            let store = ConnectedStore(identity: identity, client: page, folder: folder)
            _ = try await store.refresh(keeping: [])
            _ = try settled([first], in: database)
            let updated = try await store.refresh(keeping: [])
            var mail = try #require(updated)
            try mail.restoreFiling(from: database, for: identity)
            #expect(focused(mail) == ["reply"])
            #expect(try await store.refresh(keeping: []) == nil)
        }
    }

    @Test(arguments: [1.5, 2, 3])
    func partialPageOfOutgoingMailKeepsUnseenReplies(sentTime: TimeInterval) async throws {
        try await withDatabase { database in
            let first = email("first", time: 1)
            _ = try settled([first], in: database)
            let reply = email("reply", time: 2)
            _ = try await refresh([reply, first])
            let sent = email("sent", time: sentTime, from: identity.address, recipient: "them@example.org")
            var mail = try await refresh([sent])
            try mail.restoreFiling(from: database, for: identity)
            #expect(focused(mail) == ["reply"])
            #expect(mail.inbox.selected?.latest.remoteID == "sent")
        }
    }

    @Test func earlierRecallRebasesLaterFilingUndo() throws {
        let database = try MailDatabase()
        let first = email("first", time: 1)
        var mail = account([first])
        func queue(_ thread: MailThread) throws -> Delivery {
            var draft = Draft(space: identity.space, replyingTo: thread)
            draft.body = "Thanks"
            return try database.enqueue(draft, due: .distantFuture, settle: true, conversation: thread)
        }
        let original = try #require(mail.inbox.selected)
        let firstSend = try queue(original)
        mail.file(in: .settled, owner: firstSend.id)
        mail.updateInbox(from: account([email("reply", time: 2), first]))
        try mail.restoreFiling(from: database, for: identity)
        let latest = try #require(mail.inbox.selected)
        let secondSend = try queue(latest)
        mail.file(in: .settled, owner: secondSend.id)
        _ = try database.recall(firstSend, in: identity.space)
        try mail.restoreFiling(from: database, for: identity)
        try #require(mail.lastFiled == latest.id)
        let previous = mail
        mail.undo()
        try mail.saveLocation(thread: latest.id, to: database, replacing: previous)
        #expect(focused(mail) == ["first", "reply"])
        #expect(try database.placement(latest.id, in: identity.space)?.owner == nil)
        #expect(try database.pending(in: identity.space).map(\.id) == [secondSend.id])
    }

    @Test func damagedFilingDoesNotPreventDeliveryAndIsPreserved() async throws {
        try await withDatabase { database in
            let incoming = email("new", time: 3)
            let thread = try #require(account([incoming]).inbox.selected)
            let key = String(thread.id)
            try database.put("unknown format", in: identity.space, category: "location", key: key)
            var mail = try await refresh([incoming])
            try mail.restoreFiling(from: database, for: identity)
            #expect(focused(mail) == ["new"])
            let prior = mail
            mail.file(in: .settled)
            #expect(throws: DecodingError.self) {
                try mail.saveLocation(thread: thread.id, to: database, replacing: prior)
            }
            #expect(
                try database.records(String.self, in: identity.space, category: "location", key: key) == [
                    "unknown format"
                ])
        }
    }
}
