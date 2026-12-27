import Foundation
import MailCore
import Testing

@testable import MailApp

private actor RulePage: MailProviderClient {
    let provider: MailProvider
    private var messages: [RemoteMessage] = []
    private let body = String(repeating: "Synthetic listing at Pine Studio. ", count: 120)

    init(_ provider: MailProvider) { self.provider = provider }

    func prepare(_ round: Int) {
        let depth = provider == .gmail ? 6 : 1
        let now = Date.now
        messages = (0..<(50 * depth)).reversed().map { index in
            let conversation = index / depth
            let id = round * 300 + index + 1
            let identifier = provider == .gmail ? "mail-\(id)" : "42:\(id)"
            let group = provider == .gmail ? "group-\(round)-\(conversation)" : nil
            let position = provider == .gmail ? index % depth : index % 2
            let important = (round.isMultiple(of: 2) || conversation != 1) && position == 1
            let application = provider == .gmail && (round.isMultiple(of: 2) || conversation != 1) && position == 4
            let subject =
                application
                ? "Your application was viewed by Pine Studio"
                : important ? "Mira sent you a message" : "\(index + 1) new jobs for you"
            let raw =
                "From: LinkedIn <jobs-noreply@linkedin.com>\r\nTo: reader@example.org\r\n"
                + "Message-ID: <\(id)@example.org>\r\nSubject: \(subject)\r\n\r\n" + body
            return RemoteMessage(
                id: identifier, threadID: group, raw: Data(raw.utf8), unread: true,
                date: now.addingTimeInterval(Double(index - 300) / 10_000), sent: false)
        }
    }

    func inbox(limit: Int) -> [RemoteMessage] {
        Array(messages.prefix(provider == .gmail ? limit * 6 : limit))
    }

    func submit(_: OutgoingMail) throws { throw ProviderError.refused }
}

@MainActor
struct RulePerformanceTests {
    private struct Report: Encodable {
        let concurrentRefreshes: Int
        let arrivals: Int
        let p95MS: Double
        let p99MS: Double
        let maxMS: Double
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELIGHT_BENCHMARK"] == "1"))
    func measureBothAccountsThroughFocusListLayout() async throws {
        let local = URL.currentDirectory().appending(path: ".local")
        let suite = UUID().uuidString
        let root = local.appending(path: "tests/" + suite)
        let gmail = RulePage(.gmail)
        let iCloud = RulePage(.iCloud)
        let accounts = [gmail, iCloud].map { source in
            PreviewAccount(
                identity: MailIdentity(provider: source.provider, address: "reader@example.org"), client: source)
        }
        let session = MailSession(preview: MailPreview(accounts: accounts, root: root, defaultsSuite: suite))
        defer {
            session.accounts.defaults.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        await gmail.prepare(0)
        await iCloud.prepare(0)
        await session.open()
        let work = try #require(session.accounts.connected[.work])
        let personal = try #require(session.accounts.connected[.personal])
        session.accounts.openFocusSetup()
        let setup = try #require(session.accounts.focusSetup)
        for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
        let finished = setup.save()
        try #require(!finished && setup.step == .reviewing)
        session.accounts.closeFocusSetup()
        for account in [work, personal] {
            let category = try #require(MailRule(match: .kind(.linkedInJobs), category: "Jobs"))
            try account.saveRule(category)
        }
        let first = TestWindow(workspace: work)
        let second = TestWindow(workspace: personal)
        defer {
            first.close()
            second.close()
        }
        var elapsed: [Double] = []
        for round in 1...100 {
            await gmail.prepare(round)
            await iCloud.prepare(round)
            let start = ContinuousClock.now
            work.refreshMail()
            personal.refreshMail()
            let jobs = [work, personal].compactMap { $0.connection?.refreshTask }
            for job in jobs { await job.value }
            for window in [first, second] {
                window.host.needsLayout = true
                window.host.layoutSubtreeIfNeeded()
            }
            elapsed.append(start.duration(to: .now) / .milliseconds(1))
            let offset = round.isMultiple(of: 2) ? 0 : 1
            try #require(first.table?.numberOfRows == 50 - offset)
            try #require(second.table?.numberOfRows == 25 - offset)
            try verify(work, depth: 6)
            try verify(personal, depth: 1)
        }
        elapsed.sort()
        let report = Report(
            concurrentRefreshes: elapsed.count, arrivals: elapsed.count * 350,
            p95MS: elapsed[94], p99MS: elapsed[98], maxMS: elapsed[99])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: local.appending(path: "rule-performance.json"), options: .atomic)
        #expect(report.p95MS <= 1_000)
        #expect(report.p99MS <= 2_000)
        #expect(report.maxMS <= 5_000)
    }

    private func verify(_ workspace: Workspace, depth: Int) throws {
        let mail = workspace.session.mail
        try #require(workspace.connection?.problem == nil)
        try #require(mail.cachedThreads.count == 50)
        for thread in mail.cachedThreads {
            try #require(thread.messages.count == depth)
            let row = mail.focusRow(for: thread)
            if depth == 6 && row.inFocus {
                try #require(row.newerCount == 1 && row.category == "Jobs")
            }
            for message in thread.messages {
                let important = message.subject?.hasSuffix("new jobs for you") == false
                let actual = mail.isInFocus(thread: thread.id, message: message.id)
                try #require(actual == important)
            }
        }
    }
}
