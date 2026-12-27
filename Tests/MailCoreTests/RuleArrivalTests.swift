import Foundation
import Testing

@testable import MailCore

struct RuleArrivalTests {
    private typealias Make = RuleFixtures

    private struct Page: MailProviderClient {
        let messages: [RemoteMessage]
        func inbox(limit _: Int) -> [RemoteMessage] { messages }
        func submit(_: OutgoingMail) throws { throw ProviderError.offline }
    }

    private struct Mailbox {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let provider: MailProvider
        var space: MailSpace { provider.space }
        var identity: MailIdentity { MailIdentity(provider: provider, address: "me@example.org") }
        var cache: URL { folder.appending(path: "inbox.json") }
        var database: MailDatabase { get throws { try MailDatabase(url: folder.appending(path: "mail.sqlite")) } }

        func refresh(_ messages: [RemoteMessage]) async throws {
            let store = ConnectedStore(
                identity: identity, client: Page(messages: messages), folder: folder)
            _ = try await store.refresh(keeping: [])
        }

        func open() async throws -> AccountMail {
            let store = ConnectedStore(
                identity: identity, client: Page(messages: []), folder: folder)
            var mail = AccountMail(space: space, threads: try await store.cached(), samplesAllowed: false)
            try mail.restoreFiling(from: database, for: identity)
            mail.applyReminders(try database.reminders(in: space))
            try mail.restoreFocus(from: database)
            try mail.restoreRules(from: database)
            return mail
        }
    }

    private func withMailbox(_ provider: MailProvider = .gmail, _ body: (Mailbox) async throws -> Void) async throws {
        let mailbox = Mailbox(provider: provider)
        try FileManager.default.createDirectory(at: mailbox.folder, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: mailbox.folder) } catch { Issue.record(error) }
        }
        try await body(mailbox)
    }

    private let first = RuleFixtures.email("first", "12 new jobs matching your profile", time: 10)
    private let next = RuleFixtures.email("next", "17 new jobs matching your profile", time: 20)

    @Test func newDigestsAreSortedOnRefreshAndRelaunchWhileOtherLinkedInMailStays() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            let message = Make.email("message", "Mira sent you a message", time: 21)
            let application = Make.email("application", "Your application was viewed by Pine Studio", time: 22)
            let lookalike = Make.email("fake", "17 new jobs matching your profile", from: "jobs@example.org", time: 23)
            let page = [lookalike, application, message, next, first]
            for _ in 0..<2 {
                try await mailbox.refresh(page)
                let mail = try await mailbox.open()
                #expect(try mail.shows("first") && mail.category("first") == nil)
                #expect(try !mail.shows("next") && mail.category("next") == "Jobs")
                for id in ["message", "application", "fake"] {
                    #expect(try mail.shows(id) && mail.category(id) == nil)
                }
                #expect(mail.cachedThreads.count == 5)
            }
        }
    }

    @Test func backfillSentMailAndUnknownDatesAreLeftAlone() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            let subject = "9 new jobs for you"
            try await mailbox.refresh([
                Make.email("old", subject, time: 5), Make.email("undated", subject), first,
                Make.email("sent", subject, time: 30, sent: true),
                Make.email("archived", subject, time: 31, inInbox: false),
                Make.email("unknown", subject, time: 32, sent: nil), next,
            ])
            let mail = try await mailbox.open()
            for id in ["old", "undated", "sent", "archived", "unknown"] {
                #expect(try mail.category(id) == nil, "\(id)")
            }
            #expect(try mail.category("next") == "Jobs")
        }
    }

    @Test func anEmptyCacheAppliesOnlyToMailReceivedAfterTheRule() async throws {
        try await withMailbox { mailbox in
            let now = Date.now.timeIntervalSince1970
            _ = try mailbox.database.save(Make.digests(), in: .work)
            try await mailbox.refresh([
                Make.email("before", "9 new jobs for you", time: now - 60),
                Make.email("after", "10 new jobs for you", time: now + 30),
            ])
            let mail = try await mailbox.open()
            #expect(try mail.shows("before") && !mail.shows("after"))
        }
    }

    @Test func iCloudSequenceDecidesWhatIsNewWhenDatesAreWrong() async throws {
        try await withMailbox(.iCloud) { mailbox in
            try await mailbox.refresh([Make.email("9:21", "Hello", time: 50)])
            _ = try mailbox.database.save(Make.digests(), in: .personal)
            try await mailbox.refresh([
                Make.email("9:20", "8 new jobs for you", time: 60), Make.email("9:22", "9 new jobs for you", time: 40),
                Make.email("9:21", "Hello", time: 50),
            ])
            let mail = try await mailbox.open()
            #expect(try mail.shows("9:20") && !mail.shows("9:22"))
        }
    }

    @Test func anEmptyGmailCacheKeepsTheCutoffAcrossLaterBackfillPages() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([])
            let now = Date.now.timeIntervalSince1970
            _ = try mailbox.database.save(Make.digests(), in: .work)
            let early = Make.email("early", "8 new jobs for you", time: now - 14_400)
            let later = Make.email("later", "9 new jobs for you", time: now - 10_800)
            let new = Make.email("new", "10 new jobs for you", time: now + 60)
            try await mailbox.refresh([early])
            try await mailbox.refresh([later, early])
            try await mailbox.refresh([new, later, early])
            let mail = try await mailbox.open()
            #expect(try mail.shows("early") && mail.shows("later") && !mail.shows("new"))
            #expect(try mail.category("later") == nil && mail.category("new") == "Jobs")
        }
    }

    @Test func fieldsAreIndependentAndEachReplyQualifiesSeparately() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([Make.email("start", "Order", from: Make.shop, thread: "a", time: 1)])
            _ = try mailbox.database.save(Make.subject(["shipped"], include: false), in: .work)
            _ = try mailbox.database.save(Make.sender(category: "Shopping"), in: .work)
            _ = try mailbox.database.save(Make.subject(["refund"], category: "Travel", include: true), in: .work)
            let shipped = Make.email("shipped", "Shipped", from: Make.shop, thread: "a", time: 2)
            let start = Make.email("start", "Order", from: Make.shop, thread: "a", time: 1)
            try await mailbox.refresh([shipped, start])
            var mail = try await mailbox.open()
            #expect(try mail.shows("start") && !mail.shows("shipped") && mail.category("start") == "Shopping")
            let human = Make.email("human", "Re: Order", from: "alex@example.org", thread: "a", time: 3)
            let refund = Make.email("refund", "Refund", from: Make.shop, thread: "a", time: 4)
            try await mailbox.refresh([refund, human, shipped, start])
            mail = try await mailbox.open()
            #expect(try mail.shows("human") && mail.shows("refund") && !mail.shows("shipped"))
            #expect(try mail.category("refund") == "Shopping")
        }
    }

    @Test func manualChoicesBlocksRemindersAndSettledMailAreRespected() async throws {
        try await withMailbox { mailbox in
            let subject = "Order"
            let threads = ["plain", "category", "reminder", "settled", "legacy"]
            let before = threads.enumerated().map { index, name in
                Make.email(name, subject, from: Make.shop, thread: name, time: TimeInterval(index + 1))
            }
            try await mailbox.refresh(before)
            let database = try mailbox.database
            var mail = try await mailbox.open()
            let ids = try Dictionary(uniqueKeysWithValues: threads.map { ($0, try mail.target($0).thread) })
            func id(_ name: String) throws -> Int { try #require(ids[name]) }
            mail.categorize(thread: try id("category"), as: nil)
            try mail.saveFocus(thread: try id("category"), to: database)
            let reminded = try #require(mail.thread(try id("reminder")))
            try database.save(Reminder(reminded, kind: .snooze, due: .distantFuture), in: .work)
            try database.file(
                try id("settled"), in: .work, destination: .settled, conversation: mail.thread(try id("settled")))
            try database.file(try id("legacy"), in: .work, destination: .projects)
            _ = try database.save(Make.sender(category: "Shopping", include: false), in: .work)
            _ = try database.save(Make.sender("blocked@example.org", category: "Travel", include: true), in: .work)
            try database.update(SenderRule(address: "blocked@example.org", kind: .block), in: .work, enabled: true)
            let after = threads.enumerated().map { index, name in
                Make.email(name + "2", subject, from: Make.shop, thread: name, time: TimeInterval(index + 11))
            }
            let blocked = Make.email("blocked", "Hi", from: "blocked@example.org", time: 30)
            try await mailbox.refresh([blocked] + after + before)
            mail = try await mailbox.open()
            #expect(try !mail.shows("plain2") && mail.category("plain") == "Shopping" && mail.shows("plain"))
            #expect(try !mail.shows("category2") && mail.category("category") == nil)
            #expect(try !mail.shows("settled2") && !mail.shows("settled") && mail.category("settled") == "Shopping")
            #expect(try mail.category("legacy") == "Projects")
            #expect(try !mail.shows("blocked"))
            #expect(try !mail.shows("reminder2"))
            mail.applyReminders([])
            #expect(try mail.shows("reminder2") && mail.shows("reminder"))
        }
    }

    @Test func editingAndDeletingARuleChangeOnlyLaterMail() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            let database = try mailbox.database
            let rule = try Make.digests()
            _ = try database.save(rule, in: .work)
            try await mailbox.refresh([next, first])
            let edited = try #require(MailRule(id: rule.id, match: rule.match, category: "Reading"))
            _ = try database.save(edited, replacing: rule, in: .work)
            let third = Make.email("third", "3 new jobs for you", time: 30)
            try await mailbox.refresh([third, next, first])
            var mail = try await mailbox.open()
            #expect(try !mail.shows("next") && mail.category("next") == "Jobs")
            #expect(try mail.shows("third") && mail.category("third") == "Reading")
            try database.delete(edited, in: .work)
            let fourth = Make.email("fourth", "4 new jobs for you", time: 40)
            try await mailbox.refresh([fourth, third, next, first])
            mail = try await mailbox.open()
            #expect(try mail.shows("fourth") && mail.category("fourth") == nil && mail.category("third") == "Reading")
        }
    }

    @Test func aFailedCacheWriteIsRetriedWithoutLosingTheDecision() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: mailbox.folder.path)
            await #expect(throws: (any Error).self) { try await mailbox.refresh([next, first]) }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mailbox.folder.path)
            let cached = try await mailbox.open()
            #expect(cached.cachedThreads.count == 1)
            try await mailbox.refresh([next, first])
            let sorted = try await mailbox.open()
            #expect(try !sorted.shows("next"))
        }
    }

    @Test func manualCorrectionsWinAndSortedMailDoesNotPinTheCache() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            let database = try mailbox.database
            _ = try database.save(Make.digests(), in: .work)
            try await mailbox.refresh([next, first])
            var mail = try await mailbox.open()
            let target = try mail.target("next")
            mail.correctFocus(thread: target.thread, message: target.message, include: true)
            mail.categorize(thread: target.thread, as: nil)
            try mail.saveFocus(thread: target.thread, to: database)
            let reopened = try await mailbox.open()
            #expect(try reopened.shows("next") && reopened.category("next") == nil)
            _ = mail.undoFocus()
            #expect(try mail.category("next") == "Jobs")
            let third = Make.email("third", "3 new jobs for you", time: 30)
            try await mailbox.refresh([third])
            let kept = try await mailbox.open()
            #expect(kept.cachedThreads.count == 2)
            try await mailbox.refresh([Make.email("last", "Hello", time: 40)])
            let trimmed = try await mailbox.open()
            #expect(trimmed.cachedThreads.count == 2)
        }
    }

    @Test(arguments: [[["first"]], [[]], [["first"], [], ["first"]]])
    func mailThatLeavesThePageAndReturnsIsNotNew(pages: [[String]]) async throws {
        for savesFirst in [true, false] {
            try await withMailbox { mailbox in
                func save() throws { _ = try mailbox.database.save(Make.digests(), in: .work) }
                let seen = Make.email("seen", "15 new jobs for you", time: 11)
                try await mailbox.refresh([seen, first])
                if savesFirst { try save() }
                for page in pages { try await mailbox.refresh(page.contains("first") ? [first] : []) }
                if !savesFirst { try save() }
                try await mailbox.refresh([seen, first])
                var mail = try await mailbox.open()
                #expect(try mail.shows("seen") && mail.category("seen") == nil)
                try await mailbox.refresh([Make.email("new", "16 new jobs for you", time: 12), seen, first])
                mail = try await mailbox.open()
                #expect(try !mail.shows("new") && mail.category("new") == "Jobs" && mail.shows("seen"))
            }
        }
    }

    @Test func mailWithTheNewestDateIsRecognizedByIdentity() async throws {
        try await withMailbox { mailbox in
            let twin = Make.email("twin", "15 new jobs for you", time: 10)
            try await mailbox.refresh([twin, first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            try await mailbox.refresh([])
            try await mailbox.refresh([Make.email("new", "16 new jobs for you", time: 10), twin, first])
            let mail = try await mailbox.open()
            #expect(try mail.shows("twin") && mail.shows("first") && !mail.shows("new"))
        }
    }

    @Test func sortedMailStaysSortedAfterLeavingAndNewMailAfterALullIsSorted() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            try await mailbox.refresh([next, first])
            try await mailbox.refresh([])
            try await mailbox.refresh([])
            try await mailbox.refresh([Make.email("later", "3 new jobs for you", time: 5_000), next, first])
            let mail = try await mailbox.open()
            #expect(try !mail.shows("next") && !mail.shows("later") && mail.shows("first"))
        }
    }

    @Test func aReplyToAReturningConversationIsJudgedAlone() async throws {
        try await withMailbox { mailbox in
            let start = Make.email("start", "Order", from: Make.shop, thread: "a", time: 11)
            let hello = Make.email("hello", "Hello", from: "alex@example.org", time: 5)
            try await mailbox.refresh([start, hello])
            _ = try mailbox.database.save(Make.sender(include: false), in: .work)
            try await mailbox.refresh([hello])
            let reply = Make.email("reply", "Order", from: Make.shop, thread: "a", time: 12)
            let human = Make.email("human", "Re: Order", from: "alex@example.org", thread: "a", time: 13)
            try await mailbox.refresh([human, reply, start, hello])
            let mail = try await mailbox.open()
            #expect(try mail.shows("start") && !mail.shows("reply") && mail.shows("human"))
        }
    }

    @Test func aLostCacheKeepsTheBoundary() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([next, first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            try FileManager.default.removeItem(at: mailbox.cache)
            try await mailbox.refresh([Make.email("new", "3 new jobs for you", time: 21), next, first])
            let mail = try await mailbox.open()
            #expect(try mail.shows("first") && mail.shows("next") && !mail.shows("new"))
        }
    }

    @Test func aCacheThatCannotBeReplacedKeepsTheDecisionAndTheEarlierBoundary() async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            _ = try mailbox.database.save(Make.digests(), in: .work)
            let before = try mailbox.database.arrivalBoundary(for: mailbox.identity)
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: mailbox.cache.path)
            let failure = await #expect(throws: (any Error).self) { try await mailbox.refresh([next, first]) }
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: mailbox.cache.path)
            #expect(failure is CocoaError)
            #expect(try mailbox.database.arrivalBoundary(for: mailbox.identity) == before)
            #expect(try mailbox.database.recordKeys(in: .work, category: "rule-decision").count == 1)
            let third = Make.email("third", "3 new jobs for you", time: 30)
            try await mailbox.refresh([third, next, first])
            let mail = try await mailbox.open()
            #expect(try mail.shows("first") && !mail.shows("next") && !mail.shows("third"))
        }
    }

    @Test(arguments: [false, true], [false, true])
    func anOlderCacheDrawsTheLineAtTheUpgrade(savesFirst: Bool, damaged: Bool) async throws {
        try await withMailbox { mailbox in
            try await mailbox.refresh([first])
            let database = try mailbox.database
            let key = mailbox.identity.address
            if damaged {
                try database.put("damaged", in: .work, category: "mail-arrivals", key: key)
            } else {
                try database.remove(in: .work, category: "mail-arrivals", key: key)
            }
            if savesFirst {
                _ = try database.save(Make.digests(), in: .work)
            } else {
                try await mailbox.refresh([first, Make.email("other", "Hello", time: 9)])
                _ = try database.save(Make.digests(), in: .work)
            }
            let now = Date.now.timeIntervalSince1970
            let new = Make.email("new", "3 new jobs for you", time: now + 30)
            try await mailbox.refresh([new, next, first])
            try await mailbox.refresh([first])
            try await mailbox.refresh([Make.email("last", "4 new jobs for you", time: now + 60), new, next, first])
            let mail = try await mailbox.open()
            #expect(try mail.shows("first") && mail.shows("next") && !mail.shows("new") && !mail.shows("last"))
        }
    }

    private func moved(_ uid: String, _ subject: String, id: String, time: TimeInterval) -> RemoteMessage {
        let raw =
            "From: <\(Make.jobs)>\nTo: me@example.org\nSubject: \(subject)\n"
            + "Message-ID: <\(id)@example.org>\n\nText"
        return RemoteMessage(
            id: uid, raw: Data(raw.utf8), unread: true, date: Date(timeIntervalSince1970: time), sent: false)
    }

    @Test func iCloudMailIsRecognizedWhenItReturnsEvenUnderANewSequenceNumber() async throws {
        try await withMailbox(.iCloud) { mailbox in
            let low = moved("9:20", "Hello", id: "low", time: 50)
            try await mailbox.refresh([moved("9:21", "8 new jobs for you", id: "seen", time: 60), low])
            _ = try mailbox.database.save(Make.digests(), in: .personal)
            try await mailbox.refresh([low])
            try await mailbox.refresh([moved("9:21", "8 new jobs for you", id: "seen", time: 60), low])
            #expect(try await mailbox.open().shows("9:21"))
            try await mailbox.refresh([low])
            try await mailbox.refresh([
                moved("9:23", "9 new jobs for you", id: "new", time: 40),
                moved("9:22", "8 new jobs for you", id: "seen", time: 60), low,
            ])
            let mail = try await mailbox.open()
            #expect(try mail.shows("9:22") && !mail.shows("9:23"))
        }
    }

    @Test(arguments: [8, 10])
    func aRenumberedICloudMailboxStartsANewBoundary(validity: Int) async throws {
        try await withMailbox(.iCloud) { mailbox in
            let kept = moved("9:21", "Hello", id: "kept", time: 50)
            try await mailbox.refresh([kept])
            let database = try mailbox.database
            _ = try database.save(Make.digests(), in: .personal)
            let mail = try await mailbox.open()
            let thread = try mail.target("9:21").thread
            try database.file(thread, in: .personal, destination: .settled, conversation: mail.thread(thread))
            let page = [
                moved("\(validity):31", "8 new jobs for you", id: "a", time: 60),
                moved("\(validity):30", "7 new jobs for you", id: "b", time: 55),
            ]
            try await mailbox.refresh(page)
            try await mailbox.refresh([])
            try await mailbox.refresh([moved("\(validity):32", "9 new jobs for you", id: "c", time: 40)] + page)
            let current = try await mailbox.open()
            #expect(try current.shows("\(validity):31") && current.shows("\(validity):30"))
            #expect(try !current.shows("\(validity):32"))
        }
    }

    @Test func mailDatedAheadIsRememberedUntilItsDatePasses() throws {
        let database = try MailDatabase()
        let identity = MailIdentity(provider: .gmail, address: "me@example.org")
        let start = Date.now.addingTimeInterval(60)
        _ = try database.save(Make.digests(), in: .work)
        func threads(_ messages: [RemoteMessage]) -> [MailThread] { Make.account(messages).cachedThreads }
        func email(_ id: String, after seconds: TimeInterval) -> RemoteMessage {
            Make.email(id, "8 new jobs for you", time: start.timeIntervalSince1970 + seconds)
        }
        let base = email("base", after: -30)
        let ahead = email("ahead", after: 7_200)
        try database.recordArrivals(threads([ahead, base]), for: identity, now: start)
        let page = threads([ahead, email("new", after: 3_600), base])
        let later = start.addingTimeInterval(8_000)
        try database.applyRules(to: page, after: threads([base]), for: identity, now: later)
        let decided = try page.filter { try database.ruleDecision(for: $0.id, in: .work) != nil }
        #expect(decided.map(\.latest.remoteID) == ["new"])
    }

    @Test func theBoundaryIsStableAndBoundedWithoutMessageText() async throws {
        try await withMailbox(.iCloud) { mailbox in
            let page = (1...50).reversed().map { moved("9:\($0)", "Private words", id: "\($0)", time: 50) }
            try await mailbox.refresh(page)
            let saved = try #require(try mailbox.database.arrivalBoundary(for: mailbox.identity))
            #expect(saved.seen.count == 50 && saved.sequence == MailboxSequence(validity: 9, uid: 50))
            for page in [page, [], Array(page.suffix(3)), page] { try await mailbox.refresh(page) }
            #expect(try mailbox.database.arrivalBoundary(for: mailbox.identity) == saved)
            let stored = try #require(String(data: JSONEncoder().encode(saved), encoding: .utf8))
            #expect(!stored.contains("Private") && !stored.contains("example.org"))
        }
        let identity = MailIdentity(provider: .iCloud, address: "me@example.org")
        let database = try MailDatabase()
        for start in stride(from: 1, through: 2_401, by: 100) {
            let page = (start..<start + 100).map { moved("9:\($0)", "Hello", id: "\($0)", time: 50) }
            try database.recordArrivals(Make.account(page, space: .personal).cachedThreads, for: identity)
        }
        let saved = try #require(try database.arrivalBoundary(for: identity))
        #expect(saved.seen.count == ArrivalBoundary.seenLimit && saved.sequence?.uid == 2_500)
    }

    @Test func aDamagedRuleStopsExclusionsUntilItIsRestored() async throws {
        try await withMailbox { mailbox in
            func email(_ id: String, _ subject: String, time: TimeInterval) -> RemoteMessage {
                Make.email(id, subject, from: Make.shop, time: time)
            }
            var page = [email("start", "Weekly offers", time: 1)]
            func receive(_ message: RemoteMessage) async throws -> AccountMail {
                page.insert(message, at: 0)
                try await mailbox.refresh(page)
                return try await mailbox.open()
            }
            try await mailbox.refresh(page)
            let database = try mailbox.database
            _ = try database.save(Make.sender(category: "Shopping", include: false), in: .work)
            let narrower = try Make.subject(["application"], include: true)
            _ = try database.save(narrower, in: .work)
            var mail = try await receive(email("before", "Weekly offers", time: 2))
            #expect(try !mail.shows("before"))
            let start = try mail.target("start")
            mail.correctFocus(thread: start.thread, message: start.message, include: false)
            try mail.saveFocus(thread: start.thread, to: database)

            try database.put("damaged", in: .work, category: "mail-rule", key: narrower.id.uuidString)
            #expect(try database.mailRules(in: .work).damaged)
            _ = try await receive(email("application", "Your application", time: 3))
            mail = try await receive(email("during", "Weekly offers", time: 4))
            #expect(try mail.shows("application") && mail.shows("during") && mail.category("during") == "Shopping")
            #expect(try !mail.shows("before") && !mail.shows("start"))
            #expect(try database.mailRules(in: .work).damaged)

            try database.put(narrower, in: .work)
            _ = try await receive(email("application2", "Your application", time: 5))
            mail = try await receive(email("after", "Weekly offers", time: 6))
            #expect(try mail.shows("application2") && !mail.shows("after"))
            #expect(try mail.shows("application") && mail.shows("during") && !mail.shows("before"))
        }
    }
}
