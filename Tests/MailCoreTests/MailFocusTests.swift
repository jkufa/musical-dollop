import Foundation
import Testing

@testable import MailCore

struct MailFocusTests {
    private func remote(_ id: String, group: String, time: TimeInterval?, html: Bool = false) -> RemoteMessage {
        let raw = """
            From: \(id) <\(id)@example.com>
            To: me@example.com
            Cc: team@example.com
            Subject: Conversation \(group)
            Content-Type: \(html ? "text/html" : "text/plain")

            \(html ? "<p>A <strong>first</strong> note</p>" : "Reply \(id)")
            """
        return RemoteMessage(
            id: id, threadID: group, raw: Data(raw.utf8), unread: false,
            date: time.map(Date.init(timeIntervalSince1970:)))
    }

    @Test(arguments: [true, false])
    func earlierFocusTargetChangesOrderButKeepsReplyAndReplyAllTargets(dated: Bool) throws {
        let remotes = [
            remote("latest", group: "one", time: dated ? 3 : nil),
            remote("middle", group: "two", time: dated ? 2 : nil),
            remote("first", group: "one", time: dated ? 1 : nil, html: true),
        ]
        let data = try JSONEncoder().encode(WireMail.threads(remotes, account: "me@example.com"))
        let threads = try JSONDecoder().decode([MailThread].self, from: data)
        let one = try #require(threads.first)
        let two = try #require(threads.last)
        var mail = AccountMail(space: .personal, threads: [two, one])
        #expect(mail.inbox.threads == [one, two])
        mail.correctFocus(thread: one.id, message: one.latest.id, include: false)
        #expect(mail.inbox.threads == [two, one])
        let selected = try #require(mail.inbox.selected)
        #expect(selected == one)
        let row = mail.focusRow(for: selected)
        #expect(row.message.remoteID == "first")
        #expect(row.preview == "A first note")
        #expect(row.newerCount == 1)
        #expect(row.inFocus)
        let reply = Draft(space: .personal, replyingTo: selected, all: true)
        #expect(reply.recipient == "latest@example.com")
        #expect(reply.copies == "team@example.com")
        mail.choose(.allMail)
        #expect(mail.inbox.threads == [one, two])
        let latest = mail.focusRow(for: one)
        #expect(latest.message == one.latest)
        #expect(latest.preview == "Reply latest")
        #expect(!latest.inFocus)
        #expect(latest.newerCount == 0)
        #expect(mail.undoFocus() == one.id)
        #expect(mail.mailbox == .inbox)
        #expect(mail.inbox.threads == [one, two])
        #expect(mail.inbox.selected == one)
    }

    @Test func selectingCategoriesPreservesSearchAndUndoRestoresTheOriginalSelection() throws {
        let threads = SampleMail.work()
        var mail = AccountMail(space: .work, threads: threads)
        for id in [1, 2, 3] { mail.categorize(thread: id, as: "Travel") }
        mail.categorize(thread: 4, as: "Jobs")
        #expect(mail.inbox.threads == threads)
        mail.filter("example.com")
        mail.chooseCategory("Travel")
        mail.select(2)
        mail.chooseCategory("Jobs")
        #expect(mail.inbox.selected?.id == 4)
        mail.chooseCategory("Travel")
        #expect(mail.inbox.selected?.id == 2)
        mail.categorize(thread: 2, as: nil)
        #expect(mail.inbox.threads.map(\.id) == [1, 3])
        #expect(mail.inbox.selected?.id == 3)
        mail.choose(.allMail)
        mail.filter("pickup")
        #expect(mail.undoFocus() == 2)
        #expect(mail.mailbox == .category)
        #expect(mail.selectedCategory == "Travel")
        #expect(mail.search == "example.com")
        #expect(mail.inbox.selected?.id == 2)
        #expect(mail.inbox.threads.map(\.id) == [1, 2, 3])
        #expect(!mail.canUndoFocus)
        #expect(mail.undoFocus() == nil)
        mail.choose(.inbox)
        #expect(mail.selectedCategory == nil)
        #expect(mail.inbox.threads == threads)
    }

    @Test func correctionsAreScopedToBothThreadAndSpaceAndRejectInvalidIDs() throws {
        let database = try MailDatabase()
        let first = try #require(SampleMail.work().first)
        let duplicate = MailThread(id: 2, subject: "Separate", preview: "Other", unread: true, latest: first.latest)
        let threads = [first, duplicate]
        var work = AccountMail(space: .work, threads: threads)
        work.correctFocus(thread: 1, message: 100, include: false)
        work.correctFocus(thread: 2, message: 11, include: false)
        work.categorize(thread: 100, as: "Travel")
        #expect(!work.canUndoFocus)
        #expect(!work.isInFocus(thread: 2, message: 11))
        #expect(throws: MailStoreError.invalidChange) { try work.saveFocus(thread: 100, to: database) }
        work.categorize(thread: 1, as: "Travel")
        work.correctFocus(thread: 1, message: first.latest.id, include: false)
        try work.saveFocus(thread: 1, to: database)
        work.correctFocus(thread: 2, message: first.latest.id, include: false)
        #expect(work.inbox.threads == [first])
        var restored = AccountMail(space: .work, threads: threads)
        try restored.restoreFocus(from: database)
        #expect(restored.focusRow(for: first).category == "Travel")
        #expect(restored.focusRow(for: duplicate).category == nil)
        #expect(!restored.isInFocus(thread: 1, message: first.latest.id))
        #expect(restored.isInFocus(thread: 2, message: first.latest.id))
        #expect(!restored.canUndoFocus)
        var personal = AccountMail(space: .personal, threads: threads)
        try personal.restoreFocus(from: database)
        #expect(personal.isInFocus(thread: 1, message: first.latest.id))
        #expect(personal.focusRow(for: first).category == nil)
        #expect(try database.threads(in: .work).isEmpty)
    }

    @Test func allMailIncludesSettledSnoozedHiddenAndExcludedMessagesWhileFiltersStillNarrowFocus() throws {
        let threads = SampleMail.work(count: 6)
        var mail = AccountMail(space: .work, threads: threads)
        mail.categorize(thread: 1, as: "Jobs")
        mail.file(in: .settled)
        #expect(!mail.canUndoFocus)
        mail.correctFocus(thread: 2, message: threads[1].latest.id, include: false)
        mail.applyReminders([Reminder(threads[2], kind: .snooze, due: .distantFuture)])
        let rule = SenderRule(address: threads[3].latest.address, kind: .block)
        mail.apply(Array(mail.placements.values), rules: [rule])
        #expect(mail.inbox.threads.map(\.id) == [5, 6])
        mail.choose(.unread)
        #expect(mail.inbox.threads.map(\.id) == [6])
        mail.choose(.conversations)
        #expect(mail.inbox.threads.map(\.id) == [6])
        mail.choose(.newsletters)
        #expect(mail.inbox.threads.isEmpty)
        mail.choose(.allMail)
        #expect(mail.inbox.threads == threads)
        mail.chooseCategory("Jobs")
        #expect(mail.inbox.threads.map(\.id) == [1])
        mail.choose(.settled)
        #expect(mail.inbox.threads.map(\.id) == [1])
        mail.discardFocusUndo()
        mail.undo()
        #expect(mail.mailbox == .inbox)
        #expect(mail.inbox.selected?.id == 1)
        #expect(mail.focusRow(for: threads[0]).category == "Jobs")
    }

    @Test func legacyFoldersAreIndependentOfManualCategoryIncludingExplicitUncategorized() throws {
        let database = try MailDatabase()
        let sample = try #require(SampleMail.inbox(count: 1).first)
        let raw = Data(#"{"thread":1,"destination":"Receipts"}"#.utf8)
        let receipt = try JSONDecoder().decode(Placement.self, from: raw)
        var mail = AccountMail(space: .personal, threads: [sample])
        mail.apply([receipt], rules: [])
        #expect(mail.inbox.threads.isEmpty)
        mail.chooseCategory("Shopping")
        #expect(mail.inbox.selected == sample)
        mail.categorize(thread: 1, as: "Travel")
        #expect(mail.inbox.threads.isEmpty)
        #expect(mail.location(1) == .receipts)
        mail.categorize(thread: 1, as: nil)
        try mail.saveFocus(thread: 1, to: database)
        var restored = AccountMail(space: .personal, threads: [sample])
        restored.apply([receipt], rules: [])
        try restored.restoreFocus(from: database)
        #expect(restored.focusRow(for: sample).category == nil)
        restored.chooseCategory("Shopping")
        #expect(restored.inbox.threads.isEmpty)
        restored.choose(.receipts)
        #expect(restored.inbox.selected == sample)
        #expect(Mailbox.inbox.rawValue == "Inbox")
        for invalid in [Mailbox.allMail, .category] {
            restored.file(in: invalid)
            #expect(restored.location(1) == .receipts)
            #expect(!MailSpace.personal.sections.contains(invalid))
            #expect(throws: MailStoreError.invalidChange) {
                try database.file(1, in: .personal, destination: invalid)
            }
        }
    }
}

extension MailFocusTests {
    private struct Snapshot: MailProviderClient {
        let messages: [RemoteMessage]

        func inbox(limit _: Int) -> [RemoteMessage] { messages }
        func submit(_: OutgoingMail) throws { throw ProviderError.offline }
    }

    @Test func connectedReplyDoesNotResurfacePreviouslySettledMessages() async throws {
        let identity = MailIdentity(provider: .iCloud, address: "me@example.com")
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        func refresh(_ page: [RemoteMessage]) async throws -> AccountMail {
            let store = ConnectedStore(identity: identity, client: Snapshot(messages: page), folder: folder)
            let mail = try await store.refresh(keeping: [])
            return try #require(mail)
        }
        let first = remote("first", group: "one", time: 1)
        let reply = remote("reply", group: "one", time: 2)
        var mail = try await refresh([first])
        let old = try #require(mail.inbox.selected)
        let database = try MailDatabase(url: folder.appending(path: "mail.sqlite"))
        mail.categorize(thread: old.id, as: "Travel")
        try mail.saveFocus(thread: old.id, to: database)
        mail.file(in: .settled)
        try database.file(old.id, in: .personal, destination: .settled)
        mail.updateInbox(from: try await refresh([first]))
        #expect(mail.inbox.threads.isEmpty)
        let next = try await refresh([reply, first])
        mail.apply(try database.placements(in: .personal), rules: [])
        mail.updateInbox(from: next)
        let updated = try #require(mail.inbox.selected)
        #expect(updated.id == old.id)
        #expect(mail.focusRow(for: updated).category == "Travel")
        #expect(!mail.isInFocus(thread: old.id, message: old.latest.id))
        #expect(mail.focusRow(for: updated).message.remoteID == "reply")
        mail.correctFocus(thread: updated.id, message: updated.latest.id, include: false)
        try mail.saveFocus(thread: updated.id, to: database)
        #expect(mail.inbox.threads.isEmpty)
        var restored = next
        restored.apply(try database.placements(in: .personal), rules: [])
        try restored.restoreFocus(from: database)
        #expect(restored.inbox.threads.isEmpty)
        restored.choose(.allMail)
        #expect(restored.inbox.selected == updated)
        #expect(restored.focusRow(for: updated).category == "Travel")
    }

    @Test(arguments: [Mailbox.settled, .projects])
    func addingOneFiledMessageIsAtomicAndUndoPreservesArrivals(folder: Mailbox) throws {
        let database = try MailDatabase()
        let first = remote("first", group: "one", time: 1)
        let second = remote("second", group: "one", time: 2)
        let incoming = remote("new", group: "one", time: 3)
        func account(_ page: [RemoteMessage]) -> AccountMail {
            AccountMail(space: .work, threads: WireMail.threads(page, account: "me@example.com"), samplesAllowed: false)
        }
        var mail = account([second, first])
        let thread = try #require(mail.inbox.selected)
        let id = thread.id
        let earlier = try #require(thread.messages.first)
        try database.file(id, in: .work, destination: folder)
        mail.apply(try database.placements(in: .work), rules: [])
        mail.choose(.allMail)
        mail.correctFocus(thread: id, message: earlier.id, include: true)
        try mail.saveFocus(thread: id, to: database)
        var reopened = account([second, first])
        reopened.apply(try database.placements(in: .work), rules: [])
        try reopened.restoreFocus(from: database)
        #expect(reopened.inbox.selected == thread)
        #expect(reopened.focusRow(for: thread).message == earlier)
        #expect(reopened.focusRow(for: thread).category == (folder == .projects ? "Projects" : nil))
        var immediate = mail
        #expect(immediate.undoFocus() == id)
        #expect(immediate.location(id) == folder)
        #expect(!immediate.isInFocus(thread: id, message: earlier.id))
        mail.updateInbox(from: account([incoming, second, first]))
        #expect(mail.undoFocus() == id)
        try mail.saveFocus(thread: id, to: database)
        #expect(mail.mailbox == .allMail)
        #expect(mail.inbox.selected?.id == id)
        mail.choose(.inbox)
        let latest = try #require(mail.inbox.selected)
        #expect(mail.focusRow(for: latest).message.remoteID == "new")
        #expect(mail.focusRow(for: latest).category == (folder == .projects ? "Projects" : nil))
        #expect(!mail.isInFocus(thread: id, message: earlier.id))
        #expect(!mail.isInFocus(thread: id, message: thread.latest.id))
        mail.correctFocus(thread: id, message: latest.latest.id, include: false)
        #expect(mail.inbox.threads.isEmpty)
    }

    @Test func stalePlacementCannotPartiallySaveAFocusEdit() throws {
        let database = try MailDatabase()
        let thread = try #require(SampleMail.work().first)
        var mail = AccountMail(space: .work, threads: [thread])
        try database.file(thread.id, in: .work, destination: .settled)
        mail.apply(try database.placements(in: .work), rules: [])
        mail.correctFocus(thread: thread.id, message: thread.latest.id, include: true)
        try database.file(thread.id, in: .work, destination: .projects)
        #expect(throws: MailStoreError.conflict) { try mail.saveFocus(thread: thread.id, to: database) }
        #expect(try database.placements(in: .work).first?.destination == .projects)
        #expect(try database.records(MailFocus.self, in: .work, category: "focus").isEmpty)
    }

    @Test func predictionsCannotOverrideCorrectionsRemindersOrTheFirstCategory() throws {
        let threads = SampleMail.work(count: 4)
        var mail = AccountMail(space: .work, threads: threads)
        let low = FocusPrediction(category: "Shopping", importance: 0.1)
        let uncertain = FocusPrediction(category: "Travel", importance: nil)
        mail.applyFocusPrediction(uncertain, thread: 1, message: 11)
        mail.applyFocusPrediction(low, thread: 1, message: 13)
        #expect(mail.focusRow(for: threads[0]).category == "Travel")
        #expect(mail.isInFocus(thread: 1, message: 11))
        #expect(!mail.isInFocus(thread: 1, message: 13))
        #expect(!mail.canUndoFocus)
        mail.correctFocus(thread: 1, message: 13, include: true)
        mail.applyFocusPrediction(low, thread: 1, message: 13)
        #expect(mail.isInFocus(thread: 1, message: 13))
        mail.categorize(thread: 2, as: nil)
        mail.applyFocusPrediction(low, thread: 2, message: threads[1].latest.id)
        #expect(mail.focusRow(for: threads[1]).category == nil)
        #expect(mail.focusRow(for: threads[1]).inFocus)
        mail.applyReminders([Reminder(threads[2], kind: .followUp, due: .distantFuture)])
        mail.applyFocusPrediction(low, thread: 3, message: threads[2].latest.id)
        #expect(mail.focusRow(for: threads[2]).inFocus)
        mail.correctFocus(thread: 4, message: threads[3].latest.id, include: false)
        mail.applyFocusPrediction(uncertain, thread: 4, message: threads[3].latest.id)
        #expect(!mail.isInFocus(thread: 4, message: threads[3].latest.id))
        mail.discardFocusUndo()
        #expect(!mail.canUndoFocus)
    }
}

extension MailFocusTests {
    @Test func earlierOwnSampleRepliesNeedAnExplicitFocusDecision() throws {
        let thread = try #require(SampleMail.work().first)
        var mail = AccountMail(space: .work, threads: [thread])
        mail.correctFocus(thread: 1, message: 13, include: false)
        #expect(mail.focusRow(for: thread).message.id == 11)
        #expect(mail.focusRow(for: thread).newerCount == 2)
        #expect(!mail.isInFocus(thread: 1, message: 12))
        mail.correctFocus(thread: 1, message: 12, include: true)
        #expect(mail.focusRow(for: thread).message.id == 12)
        #expect(mail.undoFocus() == 1)
        #expect(mail.focusRow(for: thread).message.id == 11)
    }

    @Test func connectedOutgoingDetectionUsesIdentityAndKeepsAmbiguousOrSelfAddressedMessages() throws {
        let headers = [
            "From: Author <ME@example.com>\nTo: other@example.com",
            "From: alias@example.com\nTo: other@example.com",
            "From: You <other@example.com>\nTo: me@example.com",
            "From: me@example.com\nTo: me@example.com",
            "From: me@example.com\nTo: other@example.com\nCc: alias@example.com",
            "From: me@example.com\nTo: other@example.com\nDelivered-To: me@example.com",
            "From: me@example.com\nTo: other@example.com, invalid",
            "From: me@example.com",
        ]
        let earlier = headers.enumerated().map { index, value in
            RemoteMessage(
                id: String(index), threadID: "one", raw: Data((value + "\n\nTest").utf8),
                unread: false, date: Date(timeIntervalSince1970: TimeInterval(index)))
        }
        let emails = earlier + [remote("latest", group: "one", time: 10)]
        let threads = WireMail.threads(emails, account: "me@example.com", alias: "alias@example.com")
        let thread = try #require(threads.first)
        let mail = AccountMail(space: .personal, threads: threads, samplesAllowed: false)
        for (index, message) in thread.messages.enumerated() {
            #expect(mail.isInFocus(thread: thread.id, message: message.id) == (index >= 2))
        }
    }

    @Test func manualCategoryLocksOnlyTheCategoryOfFutureReplies() throws {
        let earlier = remote("first", group: "one", time: 1)
        let reply = remote("reply", group: "one", time: 2)
        let threads = WireMail.threads([earlier], account: "me@example.com")
        let thread = try #require(threads.first)
        var mail = AccountMail(space: .personal, threads: threads, samplesAllowed: false)
        mail.categorize(thread: thread.id, as: "Reading")
        let prediction = FocusPrediction(category: "Jobs", importance: 0.1)
        mail.applyFocusPrediction(prediction, thread: thread.id, message: thread.latest.id)
        #expect(mail.isInFocus(thread: thread.id, message: thread.latest.id))
        let refreshed = WireMail.threads([reply, earlier], account: "me@example.com")
        mail.updateInbox(from: AccountMail(space: .personal, threads: refreshed, samplesAllowed: false))
        let latest = try #require(mail.inbox.selected)
        mail.applyFocusPrediction(prediction, thread: thread.id, message: latest.latest.id)
        #expect(mail.focusRow(for: latest).message.id == thread.latest.id)
        #expect(mail.focusRow(for: latest).category == "Reading")
        #expect(mail.undoFocus() == thread.id)
        #expect(mail.focusRow(for: latest).category == nil)
        #expect(!mail.isInFocus(thread: thread.id, message: latest.latest.id))
        mail.correctFocus(thread: thread.id, message: latest.latest.id, include: true)
        mail.applyFocusPrediction(prediction, thread: thread.id, message: latest.latest.id)
        #expect(mail.isInFocus(thread: thread.id, message: latest.latest.id))
        #expect(mail.focusRow(for: latest).category == "Jobs")
    }
}
