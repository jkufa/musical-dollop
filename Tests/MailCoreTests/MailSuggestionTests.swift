import Foundation
import Testing

@testable import MailCore

struct MailSuggestionTests {
    private let categories = ["Travel", "Shopping"]
    private let prediction = FocusPrediction(category: "Travel", importance: 0.2)
    private let onlyFocus = MailSuggestion(category: nil, removeFromFocus: true)
    private let onlyCategory = MailSuggestion(category: "Travel", removeFromFocus: false)
    private let consent = Date(timeIntervalSince1970: 5)

    private func email(
        _ id: String = "fresh", group: String = "thread", time: TimeInterval? = 10,
        headers: String = "From: sender@example.org\nSubject: Plans", text: String = "An update"
    ) -> RemoteMessage {
        let raw = "\(headers)\n\n\(text)"
        return RemoteMessage(
            id: id, threadID: group, raw: Data(raw.utf8), unread: true,
            date: time.map(Date.init(timeIntervalSince1970:)))
    }

    private func account(_ messages: [RemoteMessage]) -> AccountMail {
        AccountMail(space: .work, threads: WireMail.threads(messages, account: "me@example.org"), samplesAllowed: false)
    }

    private func target(_ mail: AccountMail, _ id: String = "fresh") throws -> MailTarget {
        let thread = try #require(mail.cachedThreads.first { $0.messages.contains { $0.remoteID == id } })
        let message = try #require(thread.messages.first { $0.remoteID == id })
        return MailTarget(thread: thread.id, message: message.id)
    }

    @Test func detectsNewIncomingMailAcrossTheWholeCacheWithoutSendingHistory() throws {
        var previous = account([email("known", time: 8), email("old", group: "another", time: 3)])
        previous.filter("No results")
        var mail = account([
            email("known", group: "regrouped", time: 12), email("old", time: 12),
            email("before", time: 4), email("unknown", time: nil), email("backfill", time: 7),
            email("future", time: Date.distantFuture.timeIntervalSince1970),
            email("self", headers: "From: Me <ME@example.org>\nTo: me@example.org"),
            email("sent", headers: "From: me@example.org\nTo: friend@example.org"),
            email("reply", time: 9), email(),
        ])
        let expected = try [target(mail, "reply"), target(mail)]
        mail.filter("No results")
        #expect(mail.inbox.threads.isEmpty && previous.inbox.threads.isEmpty)
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: previous) == expected)
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: mail).isEmpty)
        let other = AccountMail(space: .personal, threads: [])
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: other).isEmpty)
    }

    @Test func firstRefreshExcludesPreexistingMailButAllowsAnExplicitRequest() throws {
        let mail = account([email("older", time: 4), email("at-consent", time: 5), email()])
        let latest = try target(mail)
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: account([])) == [latest])
        let older = try target(mail, "older")
        #expect(mail.suggestionRequest(for: older, categories: categories) != nil)
        #expect(mail.suggestionRequest(for: older, categories: categories, automaticSince: consent) == nil)
        #expect(mail.suggestionRequest(for: latest, categories: categories, automaticSince: consent) != nil)
    }

    @Test func iCloudSequenceRejectsBackfillAcrossThreadsAndMailboxResets() throws {
        let previous = account([email("9:21", time: 20)])
        let mail = account([
            email("9:20", group: "older", time: 30), email("9:22", time: 10), email("9:23", time: 4),
            email("10:40", group: "reset", time: 25),
        ])
        let recent = try target(mail, "9:22")
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: previous) == [recent])
    }

    @Test func requestsOnlyReadableTextAndTheTargetsOwnSubject() throws {
        let first = email(
            "first", time: 6, headers: "From: sender@example.org\nSubject: Original", text: "Earlier message")
        let latest = email(
            headers: "From: sender@example.org\nSubject: Plans\nContent-Type: text/html",
            text: "<p>Here’s a <b>new</b> message</p><script>secret</script>")
        let mail = account([first, latest])
        let selected = try target(mail)
        let request = try #require(mail.suggestionRequest(for: selected, categories: categories))
        #expect(request.message.text == "Here’s a new message")
        #expect(request.message.subject == "Plans")
        #expect(request.message.kind == nil)
        #expect(request.categories == categories)
        #expect(request.examples.isEmpty && request.context.isEmpty)
        let earlier = try target(mail, "first")
        let older = try #require(mail.suggestionRequest(for: earlier, categories: categories))
        #expect(older.message.text == "Earlier message")
        #expect(older.message.subject == "Original" && older.categories.isEmpty)
        #expect(older.examples.isEmpty && older.context.isEmpty)
        #expect(
            mail.suggestion(for: earlier, request: older, prediction: prediction, categories: categories) == onlyFocus)
        #expect(mail.suggestion(for: selected, request: older, prediction: prediction, categories: categories) == nil)
        let changed = account([email("first", time: 6, text: "Earlier message"), latest])
        #expect(changed.suggestion(for: earlier, request: older, prediction: prediction, categories: categories) == nil)
    }

    @Test func skipsPlaceholdersAndUnsafeOrIncompleteInput() throws {
        let messages = [
            email(text: "This message couldn’t be displayed."),
            email(text: "This message is large. Open Gmail to read it in full."),
            email(text: "Open this message in iCloud Mail to read the full content."),
            email(text: " \n\t"), email(text: "Data\0here"), email(text: String(repeating: "Ŧ", count: 12 * 1024)),
            email(headers: "Subject: Missing sender"),
            email(headers: "From: sender@example.org\nContent-Type: application/octet-stream"),
            email(
                headers: "From: sender@example.org\nContent-Type: text/html", text: "<img src='https://example.org'>"),
        ]
        for message in messages {
            let mail = account([message])
            let selected = try target(mail)
            #expect(mail.suggestionRequest(for: selected, categories: categories) == nil)
        }
        let legacy = MailMessage(
            id: 2, sender: "Author", address: "sender@example.org", timestamp: "", body: .html("<p>No cached text</p>"),
            remoteID: "old", outgoing: false, authored: false)
        let thread = MailThread(id: 1, subject: "Plans", preview: "", unread: true, latest: legacy)
        let mail = AccountMail(space: .work, threads: [thread], samplesAllowed: false)
        #expect(mail.suggestionRequest(for: MailTarget(thread: 1, message: 2), categories: categories) == nil)
    }

    @Test(arguments: [true, false])
    func eitherFieldCanBeApprovedFirstWithoutChangingTheOther(focusFirst: Bool) throws {
        var mail = account([email()])
        let selected = try target(mail)
        let request = try #require(mail.suggestionRequest(for: selected, categories: categories))
        func proposal() -> MailSuggestion? {
            mail.suggestion(for: selected, request: request, prediction: prediction, categories: categories)
        }
        #expect(proposal() == MailSuggestion(category: "Travel", removeFromFocus: true))
        #expect(mail.category(for: selected.thread) == nil && mail.inbox.selected?.unread == true)
        #expect(mail.isInFocus(thread: selected.thread, message: selected.message) && !mail.canUndoFocus)
        if focusFirst {
            mail.correctFocus(thread: selected.thread, message: selected.message, include: false)
            #expect(mail.inbox.threads.isEmpty)
            mail.choose(.allMail)
            #expect(proposal() == onlyCategory)
            mail.categorize(thread: selected.thread, as: "Travel")
        } else {
            mail.categorize(thread: selected.thread, as: "Travel")
            #expect(proposal() == onlyFocus)
            mail.correctFocus(thread: selected.thread, message: selected.message, include: false)
        }
        #expect(proposal() == nil)
        #expect(mail.suggestionRequest(for: selected, categories: categories) == nil)
        #expect(mail.thread(selected.thread)?.unread == true)
    }
}

extension MailSuggestionTests {
    @Test func categoryMustBeOfferedAndStillAvailableWhileUncertainScoresKeepMailVisible() throws {
        let mail = account([email()])
        let selected = try target(mail)
        let request = try #require(mail.suggestionRequest(for: selected, categories: ["Travel"]))
        func proposal(_ name: String?, _ score: Double?, current: [String] = ["Shopping", "Travel"]) -> MailSuggestion?
        {
            mail.suggestion(
                for: selected, request: request, prediction: FocusPrediction(category: name, importance: score),
                categories: current)
        }
        #expect(proposal("Shopping", 0.2) == onlyFocus)
        #expect(proposal("Travel", 0.2, current: ["Shopping"]) == onlyFocus)
        #expect(proposal("Travel", 0.2001) == onlyCategory)
        #expect(proposal("Travel", nil) == onlyCategory)
        #expect(proposal(nil, 0.2) == onlyFocus)
        #expect(proposal("Shopping", nil) == nil)
        #expect(proposal(nil, -1) == nil)
        #expect(proposal(nil, 1) == nil)
    }

    @Test func manualChoicesIncludingUncategorizedAndExplicitFocusWinIndependently() throws {
        let initial = account([email()])
        let selected = try target(initial)
        let request = try #require(initial.suggestionRequest(for: selected, categories: categories))
        func proposal(_ mail: AccountMail) -> MailSuggestion? {
            mail.suggestion(for: selected, request: request, prediction: prediction, categories: categories)
        }
        for name in ["Shopping", nil] {
            var mail = initial
            mail.categorize(thread: selected.thread, as: name)
            #expect(proposal(mail) == onlyFocus)
            #expect(mail.suggestionRequest(for: selected, categories: categories)?.categories.isEmpty == true)
            mail.correctFocus(thread: selected.thread, message: selected.message, include: true)
            #expect(proposal(mail) == nil)
            #expect(mail.suggestionRequest(for: selected, categories: categories) == nil)
        }
        var mail = initial
        mail.correctFocus(thread: selected.thread, message: selected.message, include: true)
        #expect(proposal(mail) == onlyCategory)
        #expect(mail.suggestionRequest(for: selected, categories: []) == nil)
        var legacy = initial
        let placement = Placement(thread: selected.thread, destination: .projects, owner: nil)
        legacy.apply([placement.moved(to: .inbox)], rules: [])
        #expect(proposal(legacy) == onlyFocus)
    }

    @Test func rechecksSenderRulesFilingAndRemindersBeforeApproval() throws {
        var mail = account([email()])
        let selected = try target(mail)
        let thread = try #require(mail.inbox.selected)
        let request = try #require(mail.suggestionRequest(for: selected, categories: categories))
        func proposal() -> MailSuggestion? {
            mail.suggestion(for: selected, request: request, prediction: prediction, categories: categories)
        }
        func expectUnavailable() {
            #expect(mail.suggestionRequest(for: selected, categories: categories) == nil)
            #expect(proposal() == nil)
        }
        mail.applyReminders([Reminder(thread, kind: .followUp, due: .distantFuture)])
        #expect(proposal() == onlyCategory)
        var snooze = Reminder(thread, kind: .snooze, due: .distantFuture)
        mail.applyReminders([snooze])
        expectUnavailable()
        snooze.ready = true
        mail.applyReminders([snooze])
        #expect(proposal() == onlyCategory)
        mail.applyReminders([])
        mail.apply([], rules: [SenderRule(address: thread.latest.address, kind: .block)])
        expectUnavailable()
        mail.apply([], rules: [])
        mail.file(in: .settled)
        expectUnavailable()
        let settled = try #require(mail.placements[thread.id])
        mail.apply([settled.moved(to: .inbox)], rules: [])
        expectUnavailable()
    }

    @Test func rechecksTheExactMessageAndDropsOnlyTheCategoryWhenAnotherReplyArrives() throws {
        let mail = account([email()])
        let selected = try target(mail)
        let request = try #require(mail.suggestionRequest(for: selected, categories: categories))
        func proposal(_ messages: [RemoteMessage]) -> MailSuggestion? {
            account(messages).suggestion(
                for: selected, request: request, prediction: prediction, categories: categories)
        }
        #expect(proposal([]) == nil)
        #expect(proposal([email(group: "other")]) == nil)
        #expect(proposal([email(text: "Edited message")]) == nil)
        #expect(proposal([email(headers: "From: sender@example.org\nSubject: Changed")]) == nil)
        #expect(proposal([email(headers: "From: another@example.org\nSubject: Plans")]) == nil)
        #expect(proposal([email(), email("reply", time: 15, headers: "From: next@example.org")]) == onlyFocus)
    }
}

extension MailSuggestionTests {
    private struct GmailPage: GmailTransport {
        func execute(_ request: URLRequest) throws -> (Data, Int) {
            switch request.url?.lastPathComponent {
            case "token":
                let data = try JSONSerialization.data(withJSONObject: [
                    "access_token": UUID().uuidString, "expires_in": 3600,
                ])
                return (data, 200)
            case "threads": return (Data(#"{"threads":[{"id":"ab"}]}"#.utf8), 200)
            case "ab":
                let page = """
                    {"messages":[
                      {"id":"11","labelIds":["SENT","INBOX"],"internalDate":"10000"},
                      {"id":"12","labelIds":["IMPORTANT"],"internalDate":"11000"},
                      {"id":"13","internalDate":"12000"},
                      {"id":"14","labelIds":["INBOX"],"internalDate":"13000"}]}
                    """
                return (Data(page.utf8), 200)
            case "11", "12", "13", "14":
                let raw = Data("From: another@example.org\nTo: me@example.org\n\nMessage".utf8)
                return (try JSONEncoder().encode(["raw": raw.gmailBase64]), 200)
            default: throw ProviderError.malformed
            }
        }
    }

    @Test func gmailSendAsIsProtectedAndArchivedSiblingsAreNeverSentAutomatically() async throws {
        let desktop = GmailDesktopClient(clientID: UUID().uuidString, clientSecret: UUID().uuidString)
        let credentials = GmailCredentials(address: "me@example.org", client: desktop, refreshToken: UUID().uuidString)
        let client = GmailClient(credentials: credentials, transport: GmailPage())
        let messages = try await client.inbox(limit: 1)
        let mail = account(messages)
        let latest = try target(mail, "14")
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: account([])) == [latest])
        for id in ["11", "13"] {
            let protected = try target(mail, id)
            #expect(mail.isInFocus(thread: protected.thread, message: protected.message))
            #expect(mail.suggestionRequest(for: protected, categories: categories) == nil)
        }
        let archived = try target(mail, "12")
        #expect(mail.suggestionRequest(for: archived, categories: categories) != nil)
        #expect(mail.suggestionRequest(for: archived, categories: categories, automaticSince: consent) == nil)
    }

    @Test(arguments: ["ME@example.org", "ALIAS@example.org"])
    func selfAddressedMailStaysVisibleWithoutSendingItToJev(sender: String) throws {
        let message = email("9:35", headers: "From: \(sender)\nTo: me@example.org\nDelivered-To: me@example.org")
        let threads = WireMail.threads([message], account: "me@example.org", alias: "alias@example.org")
        let cached = try JSONDecoder().decode([MailThread].self, from: JSONEncoder().encode(threads))
        let mail = AccountMail(space: .personal, threads: cached, samplesAllowed: false)
        let previous = AccountMail(space: .personal, threads: [], samplesAllowed: false)
        let selected = try target(mail, "9:35")
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: previous).isEmpty)
        #expect(mail.isInFocus(thread: selected.thread, message: selected.message))
        #expect(mail.suggestionRequest(for: selected, categories: categories) == nil)
    }

    @Test func legacyCacheWithoutAuthorshipStaysReadableUntilRefreshConfirmsTheSender() throws {
        let message = MailMessage(
            id: 2, sender: "Author", address: "sender@example.org", timestamp: "", body: .plain("An update"),
            remoteID: "old", order: MailOrder(date: .now, position: 0), outgoing: false)
        let original = MailThread(id: 1, subject: "Plans", preview: "", unread: true, latest: message)
        let decoded = try JSONDecoder().decode(MailThread.self, from: JSONEncoder().encode(original))
        let mail = AccountMail(space: .work, threads: [decoded], samplesAllowed: false)
        #expect(mail.inbox.selected == original)
        #expect(mail.newSuggestionTargets(since: consent, comparedTo: account([])).isEmpty)
        #expect(mail.suggestionRequest(for: MailTarget(thread: 1, message: 2), categories: categories) == nil)
    }
}
