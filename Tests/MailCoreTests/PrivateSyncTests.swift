import Foundation
@_spi(Pacing) @testable import MailCore
import Synchronization
import Testing

private final class MixedRelay: ImageRelay {
    private let requests = Mutex<[String]>([])
    private let unsent: String

    init(unsent: String) { self.unsent = unsent }

    func count(of source: String) -> Int { requests.withLock { $0.count { $0 == source } } }

    func carries(_: RemoteImage) -> Bool { true }

    func request(_ image: RemoteImage?, at _: Date) throws -> RelayReply {
        guard let image else { return .refused }
        requests.withLock { $0.append(image.key) }
        throw image.key == unsent ? ImageRelayError.unsent : URLError(.timedOut) as any Error
    }
}

private final class InterruptedStorage: ImageStorage {
    private let interruption = Mutex<(@Sendable () throws -> Void)?>(nil)

    func interrupt(_ body: (@Sendable () throws -> Void)?) { interruption.withLock { $0 = body } }

    func name(for key: String) -> String { key }

    func read(_: String) -> Data? { nil }

    func write(_: Data, as _: String) throws { try keep(ImageIndex()) }

    func keep(_: ImageIndex) throws {
        try interruption.withLock { $0 }?()
    }

    func clear() throws { try keep(ImageIndex()) }
}

struct PrivateSyncTests {
    private static let start = Date(timeIntervalSince1970: 1_798_126_437)
    private let clock = FakeClock(start)

    private func images(
        _ relay: FakeRelay, recipients: [String] = ["reader@example.org"], limits: CacheLimits = CacheLimits(),
        schedule: FetchSchedule = FetchSchedule()
    ) -> PrivateImages {
        PrivateImages(
            recipients: recipients, relay: relay, schedule: schedule, limits: limits,
            now: { [clock] in clock.now }, pacing: .timed { _, _ in await Task.yield() })
    }

    private func source(_ name: Int) -> String { "https://images.example/\(name).png" }

    @Test func repeatedSyncsFetchEachMessageOnce() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let first = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        for _ in 0..<4 {
            await account.sync([first])
            await account.settle()
        }
        #expect(relay.fetched == [source(1)])
        let reply = try ImageFixture.thread(
            ImageFixture.message(1, [source(1)]), ImageFixture.message(2, [source(1), source(2)]))
        await account.sync([reply])
        await account.settle()
        #expect(relay.fetched == [source(1), source(2)])
    }

    @Test func evictedImagesAreNotFetchedAgain() async throws {
        let picture = try ImageFixture.picture()
        let relay = FakeRelay(image: picture)
        let account = images(relay, limits: CacheLimits(bytes: picture.count))
        let threads = try (1...3).map { try ImageFixture.thread(ImageFixture.message($0, [source($0)])) }
        for _ in 0..<3 {
            await account.sync(threads)
            await account.settle()
        }
        #expect(relay.fetched.sorted() == (1...3).map(source))
    }

    @Test func mailAlreadyOnTheMacIsSkippedEvenWhenItResurfaces() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let old = ImageFixture.message(1, [source(1)], date: Self.start - 600)
        let resurfaced = ImageFixture.message(2, [source(2)], date: Self.start - 90 * 86_400)
        let undated = ImageFixture.message(3, [source(3)])
        let new = ImageFixture.message(4, [source(4)], date: Self.start + 60)
        try await account.skip(existing: [try ImageFixture.thread(old)])
        clock.advance(60)
        await account.sync([
            try ImageFixture.thread(old), try ImageFixture.thread(resurfaced), try ImageFixture.thread(undated),
            try ImageFixture.thread(new),
        ])
        await account.settle()
        #expect(relay.fetched == [source(4)])
        for message in [old, resurfaced, undated] {
            #expect(await account.report(for: message)?.progress == .skipped)
        }
        #expect(await account.report(for: new) == ImageReport(summary: ready(1), progress: .finished))
    }

    private func ready(_ count: Int) -> ImageSummary {
        var summary = ImageSummary()
        summary.ready = count
        return summary
    }

    @Test func unsentRequestsWaitForTheirRetryAndThenStop() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.online.withLock { $0 = false }
        let account = images(relay, schedule: FetchSchedule(retries: [.seconds(60), .seconds(600)]))
        let mail = ImageFixture.message(1, [source(1)])
        let thread = try ImageFixture.thread(mail)
        var attempts: [Int] = []
        for wait in [0.0, 59, 2, 599, 2, 86_400] {
            clock.advance(wait)
            await account.sync([thread])
            await account.settle()
            attempts.append(relay.fetched.count)
        }
        #expect(attempts == [1, 1, 2, 2, 3, 3])
        #expect(await account.report(for: mail)?.progress == .finished)
    }

    @Test func aRetrySucceedsOnceTheRelayReturns() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.online.withLock { $0 = false }
        let account = images(relay)
        let mail = ImageFixture.message(1, [source(1)])
        let thread = try ImageFixture.thread(mail)
        await account.sync([thread])
        await account.settle()
        #expect(await account.report(for: mail)?.progress == .retrying)
        relay.online.withLock { $0 = true }
        clock.advance(901)
        await account.sync([thread])
        await account.settle()
        #expect(await account.report(for: mail) == ImageReport(summary: ready(1), progress: .finished))
    }

    @Test func refusedImagesAreNotRequestedAgain() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.refuses.withLock { $0 = true }
        let account = images(relay)
        let thread = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        for _ in 0..<3 {
            await account.sync([thread])
            await account.settle()
            clock.advance(86_400)
        }
        #expect(relay.fetched.count == 1)
    }

    @Test func everyAddressTheMailReachedCountsAsTheReader() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let addressed = ["alias", "shop"].map { "https://images.example/\($0)@example.net/card.png" }
        let toAlias = ImageFixture.message(1, [addressed[0]], deliveredTo: "Alias@example.net")
        let toShop = ImageFixture.message(2, [addressed[1], source(2)])
        account.recognize(recipients: ["reader@example.org", "shop@example.net"])
        await account.sync([try ImageFixture.thread(toAlias), try ImageFixture.thread(toShop)])
        await account.settle()
        #expect(relay.fetched == [source(2)])
        #expect(await account.report(for: toAlias)?.summary.personal == 1)
    }

    @Test func recognizingAnotherAddressKeepsImagesAndDropsQueuedWork() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = PrivateImages(recipients: ["reader@example.org"], relay: relay, pacing: .released)
        let kept = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        let queued = try ImageFixture.thread(
            ImageFixture.message(2, ["https://images.example/alias@example.net/card.png"]))
        await account.sync([kept])
        await account.releaseRound()
        await account.settle()
        await account.sync([kept, queued])
        account.recognize(recipients: ["reader@example.org", "alias@example.net"])
        await account.sync([kept, queued])
        await account.releaseRound()
        await account.settle()
        #expect(relay.fetched == [source(1)])
        #expect(await account.open([source(1)], inline: [:]).count == 1)
    }

    @Test func manyMessagesStayWithinTheQueueAndAreAllFetchedEventually() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = PrivateImages(
            recipients: [], relay: relay, schedule: FetchSchedule(roundSize: 64, pendingLimit: 64), pacing: .released)
        let messages = (0..<4).map { index in
            ImageFixture.message(index, (0..<30).map { source(index * 100 + $0) })
        }
        let threads = try messages.map { try ImageFixture.thread($0) }
        for expected in [[30, 30, 4, 0], [0, 0, 26, 30]] {
            await account.sync(threads)
            var waiting: [Int] = []
            for message in messages { waiting.append(await account.report(for: message)?.summary.waiting ?? -1) }
            #expect(waiting == expected)
            await account.releaseRound()
            await account.settle()
        }
        #expect(relay.fetched.count == 120)
        #expect(Set(relay.fetched).count == 120)
    }

    @Test func plainMailAndTrackersNeedNoRequests() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let plain = MailMessage(
            id: 1, sender: "A", address: "a@example.com", timestamp: "Today", body: .plain("Hi"), remoteID: "one")
        let pixel = ImageFixture.message(2, ["https://images.example/wf/open?upn=1"])
        await account.sync([try ImageFixture.thread(plain), try ImageFixture.thread(pixel)])
        await account.settle()
        #expect(relay.isIdle)
        #expect(await account.report(for: plain) == nil)
        #expect(await account.report(for: pixel)?.summary.trackers == 1)
    }

    @Test(.timeLimit(.minutes(1))) func arrivalsAreAnnounced() async throws {
        let account = PrivateImages(
            recipients: [], relay: FakeRelay(image: try ImageFixture.picture()), pacing: .released)
        var changes = account.changes.makeAsyncIterator()
        let mail = ImageFixture.message(1, [source(1)])
        await account.sync([try ImageFixture.thread(mail)])
        #expect(await changes.next() != nil)
        #expect(await account.report(for: mail)?.summary.waiting == 1)
        await account.releaseRound()
        #expect(await changes.next() != nil)
        #expect(await account.report(for: mail)?.summary.ready == 1)
    }

    @Test(.timeLimit(.minutes(1))) func anOverlappingSyncNeverRepeatsFinishedWork() async throws {
        let relay = StallingRelay()
        let account = PrivateImages(
            recipients: [], relay: relay, schedule: FetchSchedule(roundSize: 1),
            pacing: .timed { _, _ in await Task.yield() })
        let thread = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        async let delayed: Void = account.sync([thread])
        while !relay.isStalled { await Task.yield() }
        await account.sync([thread])
        await account.settle()
        relay.proceed()
        await delayed
        await account.settle()
        #expect(relay.requests == 1)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func skippingCoversMailThatIsAlreadyBeingScheduled(queued: Bool) async throws {
        let relay = StallingRelay(stalls: !queued)
        let account = PrivateImages(recipients: [], relay: relay, pacing: .released)
        let thread = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        async let delayed: Void = account.sync([thread])
        while !queued, !relay.isStalled { await Task.yield() }
        if queued { await delayed }
        try await account.skip(existing: [thread])
        relay.proceed()
        if !queued { await delayed }
        await account.sync([thread])
        await account.releaseRound()
        await account.settle()
        #expect(relay.requests == 0)
    }

    enum Ambiguity: CaseIterable, Sendable {
        case connection, timeout, cancellation, unexpected

        var error: any Error {
            switch self {
            case .connection: URLError(.cannotConnectToHost)
            case .timeout: URLError(.timedOut)
            case .cancellation: CancellationError()
            case .unexpected: CocoaError(.coderInvalidValue)
            }
        }
    }

    @Test(arguments: Ambiguity.allCases) func aRequestThatMayHaveLeftIsNeverRepeated(_ kind: Ambiguity) async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.online.withLock { $0 = false }
        relay.failure.withLock { $0 = kind.error }
        let account = images(relay, schedule: FetchSchedule(retries: [.seconds(1), .seconds(1)]))
        let mail = ImageFixture.message(1, [source(1), source(2)])
        let thread = try ImageFixture.thread(mail)
        for _ in 0..<4 {
            await account.sync([thread])
            await account.settle()
            relay.online.withLock { $0 = true }
            clock.advance(86_400)
        }
        #expect(relay.fetched.sorted() == [source(1), source(2)])
        let report = try #require(await account.report(for: mail))
        #expect(report.progress == .finished)
        #expect(report.summary.unavailable == 2)
    }

    @Test func onlyTheUnsentPartOfARoundIsTriedAgain() async throws {
        let relay = MixedRelay(unsent: source(1))
        let account = PrivateImages(
            recipients: [], relay: relay, schedule: FetchSchedule(retries: [.zero, .zero]),
            now: { [clock] in clock.now },
            pacing: .timed { _, _ in await Task.yield() })
        let thread = try ImageFixture.thread(ImageFixture.message(1, [source(1), source(2)]))
        for _ in 0..<4 {
            await account.sync([thread])
            await account.settle()
        }
        #expect(relay.count(of: source(1)) == 3)
        #expect(relay.count(of: source(2)) == 1)
    }

    @Test(.timeLimit(.minutes(1))) func aMessageThatJoinsARequestSharesItsOutcome() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let relay = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            await Task { for await _ in gate.stream { break } }.value
        }
        relay.online.withLock { $0 = false }
        relay.failure.withLock { $0 = URLError(.networkConnectionLost) }
        let account = PrivateImages(
            recipients: [], relay: relay, schedule: FetchSchedule(roundSize: 1), now: { [clock] in clock.now },
            pacing: .timed { _, _ in await Task.yield() })
        let first = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        let second = try ImageFixture.thread(ImageFixture.message(2, [source(1)]))
        await account.sync([first])
        for await _ in started.stream { break }
        await account.sync([first, second])
        account.recognize(recipients: ["new@example.org"])
        await account.sync([first, second])
        gate.continuation.finish()
        await account.settle()
        await account.sync([first, second])
        await account.settle()
        #expect(relay.fetched == [source(1)])
    }

    @Test func aRetryOnlyRepeatsTheImagesThatFailed() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.failing.withLock { $0 = [source(2)] }
        let account = images(relay, limits: CacheLimits(entries: 1))
        let thread = try ImageFixture.thread(ImageFixture.message(1, [source(1), source(2), source(3)]))
        await account.sync([thread])
        await account.settle()
        clock.advance(901)
        await account.sync([thread])
        await account.settle()
        #expect(relay.fetched.sorted() == [source(1), source(2), source(2), source(3)])
    }

    @Test func aPlaceholderDoesNotUseUpTheMessage() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let full = ImageFixture.message(1, [source(1)])
        let placeholder = MailMessage(
            id: 1, sender: "News", address: "news@example.com", timestamp: "Today", body: .plain("Large message"),
            remoteID: full.remoteID)
        await account.sync([try ImageFixture.thread(placeholder)])
        await account.sync([try ImageFixture.thread(full)])
        await account.settle()
        #expect(relay.fetched == [source(1)])
    }

    @Test func fragmentsNameTheSameImage() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let sources = ["", "#red", "#green"].map { source(1) + $0 }
        await account.sync([try ImageFixture.thread(ImageFixture.message(1, sources))])
        await account.settle()
        #expect(relay.fetched == [source(1)])
        #expect(await account.open(sources, inline: [:]).count == 3)
    }

    @Test func anAddressSeenInOneMessageProtectsEveryOther() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let addressed = ImageFixture.message(2, ["https://images.example/alias@example.net/card.png"])
        let toAlias = ImageFixture.message(1, [source(1)], deliveredTo: "alias@example.net")
        await account.sync([try ImageFixture.thread(addressed), try ImageFixture.thread(toAlias)])
        await account.settle()
        #expect(relay.fetched == [source(1)])
        #expect(await account.report(for: addressed)?.summary.personal == 1)
    }

    @Test func onlyMailSentAfterTurningOnIsNew() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let chosen = clock.now
        clock.advance(10)
        try await account.skip(existing: [], since: chosen)
        let dates = [-86_400, -1, 0, 1].map(chosen.addingTimeInterval) + [nil]
        for (index, date) in dates.enumerated() {
            await account.sync([try ImageFixture.thread(ImageFixture.message(index, [source(index)], date: date))])
        }
        await account.settle()
        #expect(relay.fetched == [source(3)])
    }

    @Test func aCorrectedClockNeitherHidesNewMailNorRepeatsARequest() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        clock.advance(3 * 86_400)
        try await account.skip(existing: [])
        clock.advance(1)
        relay.online.withLock { $0 = false }
        let early = try ImageFixture.thread(ImageFixture.message(1, [source(1)], date: clock.now))
        await account.sync([early])
        await account.settle()
        clock.advance(-3 * 86_400)
        relay.online.withLock { $0 = true }
        await account.sync([early])
        clock.advance(1)
        let new = try ImageFixture.thread(ImageFixture.message(2, [source(2)], date: clock.now))
        await account.sync([early, new])
        await account.settle()
        #expect(relay.fetched == [source(1), source(2)])
        clock.advance(3 * 86_400 + 901)
        await account.sync([early, new])
        await account.settle()
        #expect(relay.fetched == [source(1), source(2)])
    }

    @Test func aFullLedgerKeepsEveryDecisionAboutCachedMail() {
        var ledger = MailLedger()
        let mail = (0..<9_000).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        ledger.start(after: mail, since: Self.start, at: Self.start)
        for _ in 0..<2 {
            _ = ledger.see(mail, at: Self.start)
            #expect(!mail.contains { ledger.isDue($0, at: Self.start) })
        }
        #expect(mail.allSatisfy { ledger.standing(of: $0) == .skipped })
        #expect(ledger.isDue(MailLedger.Arrival(token: "new", date: Self.start + 1), at: Self.start + 1))
    }

    @Test func aLateAliasHoldsBackImagesThatAreAlreadyQueued() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = PrivateImages(recipients: [], relay: relay, pacing: .released)
        let named = ImageFixture.message(1, ["https://images.example/alias@example.net/card.png"])
        let toAlias = ImageFixture.message(2, [], deliveredTo: "alias@example.net")
        await account.sync([try ImageFixture.thread(named)])
        await account.sync([try ImageFixture.thread(named, toAlias)])
        #expect(await account.report(for: named)?.summary.personal == 1)
        await account.releaseRound()
        await account.settle()
        #expect(relay.isIdle)
    }

    @Test(.timeLimit(.minutes(1))) func anAliasLearnedWhileMailIsBeingReadStillCounts() async throws {
        let relay = StallingRelay()
        let account = PrivateImages(recipients: [], relay: relay, pacing: .released)
        let named = try ImageFixture.thread(
            ImageFixture.message(1, ["https://images.example/alias@example.net/card.png"]))
        let toAlias = try ImageFixture.thread(ImageFixture.message(2, [], deliveredTo: "alias@example.net"))
        async let delayed: Void = account.sync([named])
        while !relay.isStalled { await Task.yield() }
        await account.sync([toAlias])
        relay.proceed()
        await delayed
        await account.releaseRound()
        await account.settle()
        #expect(relay.requests == 0)
    }

    @Test func skippedMailStillTeachesItsAddress() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        let toAlias = ImageFixture.message(1, [], deliveredTo: "alias@example.net", date: Self.start)
        let named = ImageFixture.message(
            2, ["https://images.example/alias@example.net/card.png"], date: Self.start)
        try await account.skip(existing: [try ImageFixture.thread(toAlias)])
        await account.sync([try ImageFixture.thread(named)])
        await account.settle()
        #expect(relay.isIdle)
    }

    @Test func aTrimmedDecisionIsNotForgotten() {
        var ledger = MailLedger()
        let mail = (0...8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        ledger.start(after: mail, since: Self.start, at: Self.start)
        _ = ledger.see(Array(mail.dropFirst()), at: Self.start + 1)
        _ = ledger.see(mail, at: Self.start + 2)
        #expect(!mail.contains { ledger.isDue($0, at: Self.start + 2) })
        _ = ledger.see([], at: Self.start - 3_600)
        #expect(!mail.contains { ledger.isDue($0, at: Self.start) })
    }

    @Test func mailDatedInTheFutureWaitsForItsDateAndIsStillRemembered() {
        let mail = MailLedger.Arrival(token: "early", date: Self.start + 60)
        var ledger = MailLedger()
        #expect(!ledger.isDue(mail, at: Self.start))
        #expect(ledger.isDue(mail, at: Self.start + 60))
        ledger.start(after: [mail], since: Self.start, at: Self.start)
        let later = Self.start + 46 * 86_400
        let forgot = ledger.see([], at: later)
        #expect(forgot)
        #expect(!ledger.isDue(mail, at: later))
        #expect(ledger.isDue(MailLedger.Arrival(token: "new", date: later), at: later))
    }

    @Test func aBusyMailboxDelaysNewMailInsteadOfGivingUp() throws {
        var ledger = MailLedger()
        let names = (0..<64).map { "\($0)" }
        let busy = (0..<512).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        let late = MailLedger.Arrival(token: "late", date: Self.start)
        for mail in busy { ledger.admit(mail, wanting: names, at: Self.start) }
        ledger.admit(late, wanting: ["other"], at: Self.start)
        #expect(ledger.standing(of: late) == nil)
        #expect(ledger.isDue(late, at: Self.start))
        ledger.claim([names[0]], at: Self.start)
        ledger.admit(late, wanting: ["other"], at: Self.start)
        #expect(ledger.standing(of: late) == nil)
        ledger.resolve(names[0], as: .stored(1), at: Self.start, retries: [])
        ledger.admit(late, wanting: ["other"], at: Self.start)
        #expect(ledger.wants("other", for: late))
    }

    @Test func aFullLedgerDropsFinishedMailFirst() throws {
        var ledger = MailLedger()
        let busy = MailLedger.Arrival(token: "busy", date: Self.start - 30)
        let finished = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        ledger.admit(busy, wanting: ["photo"], at: Self.start)
        for mail in finished { ledger.admit(mail, wanting: [], at: Self.start) }
        _ = ledger.see(finished + [busy], at: Self.start + 1)
        #expect(ledger.wants("photo", for: busy))
        #expect(ledger.isDue(busy, at: Self.start + 1))
        #expect(!finished.contains { ledger.isDue($0, at: Self.start + 1) })
    }

    @Test func aLedgerFullOfUnfinishedMailHoldsNewMailBack() {
        var ledger = MailLedger()
        let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        let late = MailLedger.Arrival(token: "late", date: Self.start + 1)
        for mail in busy { ledger.admit(mail, wanting: ["\(mail.token).png"], at: Self.start) }
        ledger.admit(late, wanting: ["photo"], at: Self.start + 1)
        #expect(ledger.isDue(late, at: Self.start + 1))
        #expect(!ledger.wants("photo", for: late))
        ledger.claim(["0.png"], at: Self.start + 1)
        ledger.resolve("0.png", as: .missing, at: Self.start + 1, retries: [])
        ledger.admit(late, wanting: ["photo"], at: Self.start + 1)
        #expect(ledger.wants("photo", for: late))
        _ = ledger.see(busy + [late], at: Self.start + 2)
        #expect(ledger.wants("photo", for: late))
        #expect(busy.dropFirst().allSatisfy { ledger.standing(of: $0) == .started })
    }

    @Test func mailHeldBackOutlivesNewerFinishedMail() {
        var ledger = MailLedger()
        let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        let late = MailLedger.Arrival(token: "late", date: Self.start + 1)
        let newer = ["finished", "empty"].map { MailLedger.Arrival(token: $0, date: Self.start + 2) }
        let plain = MailLedger.Arrival(token: "plain", date: Self.start - 1, hasMarkup: false)
        let all = busy + [late, plain] + newer
        ledger.admit(newer[0], wanting: [], at: Self.start + 2)
        for mail in busy { ledger.admit(mail, wanting: ["logo"], at: Self.start + 2) }
        _ = ledger.see(all, at: Self.start + 2)
        #expect(ledger.isDue(late, at: Self.start + 2))
        ledger.admit(late, wanting: ["photo"], at: Self.start + 2)
        ledger.admit(newer[1], wanting: [], at: Self.start + 2)
        #expect(ledger.standing(of: newer[1]) == nil)
        _ = ledger.see(all, at: Self.start + 3)
        #expect(ledger.isDue(late, at: Self.start + 3))
        ledger.claim(["logo"], at: Self.start + 3)
        ledger.admit(late, wanting: ["photo"], at: Self.start + 3)
        #expect(!ledger.wants("photo", for: late))
        ledger.resolve("logo", as: .missing, at: Self.start + 3, retries: [])
        ledger.admit(late, wanting: ["photo"], at: Self.start + 3)
        _ = ledger.see(all, at: Self.start + 4)
        #expect(ledger.wants("photo", for: late))
        #expect(!busy.contains { ledger.isDue($0, at: Self.start + 4) })
        #expect(ledger.standing(of: plain) == .skipped)
    }

    @Test func mailHeldBackSurvivesAShortAbsence() throws {
        for (days, survives) in [(3.0, true), (5, false)] {
            var ledger = MailLedger()
            let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
            let late = MailLedger.Arrival(token: "late", date: Self.start + 1)
            let newer = MailLedger.Arrival(token: "newer", date: Self.start + 2)
            ledger.admit(newer, wanting: [], at: Self.start + 2)
            for mail in busy { ledger.admit(mail, wanting: ["logo"], at: Self.start + 2) }
            ledger.admit(late, wanting: ["photo"], at: Self.start + 2)
            ledger = try JSONDecoder().decode(MailLedger.self, from: JSONEncoder().encode(ledger))
            let later = Self.start + 2 + days * 86_400
            _ = ledger.see(busy + [newer], at: later)
            #expect(ledger.isDue(late, at: later) == survives)
        }
    }

    @Test func mailHeldBackNeverMakesTheRecordOutgrowItsFile() throws {
        var ledger = MailLedger()
        func mail(_ index: Int) -> MailLedger.Arrival {
            MailLedger.Arrival(
                token: String(repeating: "-", count: 58) + "\(100_000 + index)", date: Self.start - Double(index))
        }
        let busy = (0..<512).map(mail)
        let late = mail(100_000)
        let names = (0..<64).map { String(repeating: "-", count: 14) + "\(10 + $0)" }
        for item in busy {
            ledger.admit(item, wanting: names.dropLast(item.token == busy[0].token ? 1 : 0), at: Self.start)
        }
        for batch in 1...8 {
            let new = (batch * 5_000..<(batch + 1) * 5_000).map(mail)
            _ = ledger.see(busy + [late] + new, at: Self.start)
            for item in [late] + new {
                ledger.admit(item, wanting: item.token == late.token ? ["photo", "logo"] : [], at: Self.start)
            }
        }
        _ = ledger.see(busy + [late], at: Self.start)
        #expect(try JSONEncoder().encode(ledger).count < 6_000_000)
        #expect(busy.allSatisfy { ledger.standing(of: $0) == .started })
        let fresh = MailLedger.Arrival(token: "fresh", date: Self.start + 1)
        ledger.admit(fresh, wanting: ["photo"], at: Self.start + 1)
        #expect(ledger.wants("photo", for: fresh))
    }

    @Test func aFullLedgerIsNotSavedAgainForMailItHoldsBack() {
        var ledger = MailLedger()
        let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        for mail in busy { ledger.admit(mail, wanting: ["logo"], at: Self.start) }
        let shelf = ImageShelf(
            protection: .background, policy: ImagePolicy(recipients: []), index: ImageIndex(mail: ledger),
            limits: CacheLimits(), at: Self.start)
        let late = MailLedger.Arrival(token: "late", date: Self.start)
        #expect(shelf.due([late], at: Self.start, epoch: shelf.epoch) == ["late"])
        #expect(!shelf.canUse(late, at: Self.start, limit: 64))
        let version = shelf.version
        #expect(!shelf.canUse(late, at: Self.start + 1, limit: 64))
        #expect(shelf.canUse(busy[0], at: Self.start, limit: 64))
        #expect(shelf.reserve(["photo"], for: late, at: Self.start, limit: 64, epoch: shelf.epoch).isEmpty)
        #expect(shelf.version == version)
    }

    @Test func aSyncUsesOnlyMailDatedBeforeItStarted() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let clock = FakeClock(Self.start + 62)
        let account = PrivateImages(recipients: [], relay: relay, now: { clock.now }, pacing: .released)
        let mail = ImageFixture.message(1, [source(1)], date: Self.start + 61)
        let thread = try ImageFixture.thread(mail)
        for (moment, count) in [(Self.start, 0), (Self.start + 61, 1)] {
            await account.sync([thread], at: moment)
            await account.releaseRound()
            await account.settle()
            #expect(relay.fetched.count == count)
            #expect((PrivateImages.latestDate(in: [thread], by: moment) != nil) == (count == 1))
        }
    }

    @Test(arguments: [true, false]) func aCopyDatedAfterTheSyncStartedWaits(isPlaceholder: Bool) async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = PrivateImages(recipients: [], relay: relay, now: { Self.start + 62 }, pacing: .released)
        let copies = try [(isPlaceholder ? [] : [source(1)], -1.0), ([source(1)], 61)].map { sources, offset in
            try ImageFixture.thread(ImageFixture.message(1, sources, date: Self.start + offset))
        }
        await account.sync(copies.reversed(), at: Self.start)
        await account.releaseRound()
        await account.settle()
        #expect(relay.isIdle)
    }

    @Test(arguments: [[[0, 1], [0, 1], [0]], [[0], [0, 1]], [[0], [1]], [[0], [0], [0, 1], [1]]])
    func copiesWithDifferentDatesCountAsOneMessage(present: [[Int]]) async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.failure.withLock { $0 = URLError(.timedOut) }
        relay.online.withLock { $0 = false }
        let clock = FakeClock(Self.start)
        let account = PrivateImages(recipients: [], relay: relay, now: { clock.now }, pacing: .released)
        let copies = try [-5.0, 1].map { offset in
            try ImageFixture.thread(ImageFixture.message(-1, [source(1)], date: Self.start + offset))
        }
        let others = try (0..<8_192).map { index in
            try ImageFixture.thread(ImageFixture.message(index, [], date: Self.start - 2))
        }
        clock.advance(2)
        await account.sync(others, at: Self.start)
        for (day, indices) in present.enumerated() {
            clock.advance(day == 0 ? 0 : 86_401)
            await account.sync(others + indices.map { copies[$0] }, at: day == 0 ? Self.start : clock.now)
            await account.releaseRound()
            await account.settle()
        }
        #expect(relay.fetched == [source(1)])
    }

    @Test func aSyncThatStartsLateKeepsFreshFailures() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.failure.withLock { $0 = URLError(.timedOut) }
        relay.online.withLock { $0 = false }
        let clock = FakeClock(Self.start)
        let account = PrivateImages(recipients: [], relay: relay, now: { clock.now }, pacing: .released)
        let threads = try [1, 2].map { index in
            try ImageFixture.thread(ImageFixture.message(index, [source(1)], date: Self.start - 1))
        }
        await account.sync([threads[0]])
        clock.advance(86_401)
        await account.releaseRound()
        await account.settle()
        await account.sync(threads, at: Self.start)
        await account.releaseRound()
        await account.settle()
        #expect(relay.fetched == [source(1)])
    }

    @Test func laterMailHeldBackIsRememberedToo() {
        var ledger = MailLedger()
        let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        let late = [1.0, 2].map { MailLedger.Arrival(token: "late \($0)", date: Self.start + $0) }
        let newer = [1.5, 3].map { MailLedger.Arrival(token: "newer \($0)", date: Self.start + $0) }
        for mail in newer { ledger.admit(mail, wanting: [], at: Self.start + 3) }
        for mail in busy { ledger.admit(mail, wanting: ["logo"], at: Self.start + 3) }
        ledger.admit(late[0], wanting: ["photo"], at: Self.start + 3)
        let refused = Self.start + 2 * 86_400
        _ = ledger.see(busy + newer + [late[1]], at: refused)
        ledger.admit(late[1], wanting: ["photo"], at: refused)
        for (moment, expected) in [(refused + 5, [true, true]), (refused + 2 * 86_400 + 5, [false, true])] {
            _ = ledger.see(busy + newer, at: moment)
            #expect(late.map { ledger.isDue($0, at: moment) } == expected)
        }
    }

    @Test func olderMailHeldBackLaterThatDayWaitsJustAsLong() {
        var ledger = MailLedger()
        let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        let late = [2.0, 1].map { MailLedger.Arrival(token: "late \($0)", date: Self.start + $0) }
        let newer = MailLedger.Arrival(token: "newer", date: Self.start + 3)
        ledger.admit(newer, wanting: [], at: Self.start + 3)
        for mail in busy { ledger.admit(mail, wanting: ["logo"], at: Self.start + 3) }
        for (mail, hours) in zip(late, [0.0, 23]) {
            let refused = Self.start + 3 + hours * 3_600
            _ = ledger.see(busy + [newer, mail], at: refused)
            ledger.admit(mail, wanting: ["photo"], at: refused)
        }
        let later = Self.start + 3 + 95 * 3_600
        _ = ledger.see(busy + [newer], at: later)
        #expect(ledger.isDue(late[1], at: later))
    }

    @Test func mailHeldBackIsDatedByItsOldestCopy() {
        var ledger = MailLedger()
        let busy = (0..<8_192).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        let late = MailLedger.Arrival(token: "late", date: Self.start + 3, oldest: Self.start + 1)
        let newer = MailLedger.Arrival(token: "newer", date: Self.start + 2)
        ledger.admit(newer, wanting: [], at: Self.start + 3)
        for mail in busy { ledger.admit(mail, wanting: ["logo"], at: Self.start + 3) }
        for present in [[late], []] {
            _ = ledger.see(busy + [newer] + present, at: Self.start + 3)
            #expect(ledger.isDue(late, at: Self.start + 3))
            ledger.admit(late, wanting: ["photo"], at: Self.start + 3)
        }
    }

    @Test func manyRecentFailuresHoldNewMailBackForADay() {
        var ledger = MailLedger()
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        for batch in 0..<8 {
            ledger.claim(Set((0..<8_192).map { index in "\(batch) \(index)" }), at: Self.start)
        }
        ledger.reopen()
        ledger.admit(mail, wanting: ["photo"], at: Self.start)
        #expect(!ledger.wants("photo", for: mail))
        _ = ledger.see([mail], at: Self.start + 86_401)
        ledger.admit(mail, wanting: ["photo"], at: Self.start + 86_401)
        #expect(ledger.wants("photo", for: mail))
    }

    @Test func aNewCacheStartsAfterMailAnEarlierOneCovered() {
        let mail = MailLedger.Arrival(token: "mail", date: Self.start + 5)
        #expect(MailLedger.recovering(at: Self.start).standing(of: mail) == nil)
        #expect(MailLedger.recovering(after: Self.start + 5, at: Self.start).standing(of: mail) == .skipped)
        #expect(MailLedger.recovering(after: Self.start + 2 * 86_400, at: Self.start).standing(of: mail) == nil)
    }

    @Test func imagesWithSimilarNamesAreKeptApart() {
        var ledger = MailLedger()
        let names = ["1", "2"].map { String(repeating: "0", count: 15) + $0 }
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        ledger.admit(mail, wanting: names, at: Self.start)
        ledger.claim([names[0]], at: Self.start)
        #expect(names.map { ledger.wants($0, for: mail) } == [false, true])
        #expect(names.map { ledger.isReady($0, at: Self.start) } == [false, true])
    }

    @Test func mailThatLeftTheInboxStopsHoldingUpNewMail() throws {
        var ledger = MailLedger()
        let names = (0..<64).map { "\($0)" }
        let mail = (0..<512).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        for item in mail { ledger.admit(item, wanting: names, at: Self.start) }
        ledger = try JSONDecoder().decode(MailLedger.self, from: JSONEncoder().encode(ledger))
        let admitted = [1.0, 2, 4].map { days in
            let now = Self.start + days * 86_400
            let late = MailLedger.Arrival(token: "late", date: now)
            _ = ledger.see([mail[0], late], at: now)
            ledger.admit(late, wanting: ["other"], at: now)
            return ledger.wants("other", for: late)
        }
        #expect(admitted == [false, false, true])
        #expect(ledger.standing(of: mail[0]) == .started)
        #expect(ledger.standing(of: mail[1]) == .finished)
    }

    @Test func mailThatLeavesDuringARequestGivesItsRoomBack() {
        var ledger = MailLedger()
        let names = (0..<64).map { "\($0)" }
        let gone = (0..<512).map { MailLedger.Arrival(token: "\($0)", date: Self.start) }
        for mail in gone { ledger.admit(mail, wanting: names, at: Self.start) }
        let later = Self.start + 3.1 * 86_400
        ledger.claim([names[0]], at: later)
        _ = ledger.see([], at: later)
        ledger.resolve(names[0], as: .unsent, at: later, retries: [.seconds(900)])
        #expect(gone.allSatisfy { ledger.standing(of: $0) == .finished })
        let new = (0..<512).map { MailLedger.Arrival(token: "new \($0)", date: later) }
        for mail in new { ledger.admit(mail, wanting: names, at: later) }
        #expect(new.allSatisfy { ledger.wants(names[0], for: $0) })
    }

    @Test(arguments: [-1.0, 1]) func mailIsGivenAFewDaysToComeBack(direction: Double) {
        var ledger = MailLedger()
        let mail = MailLedger.Arrival(token: "mail", date: Self.start - 90 * 86_400)
        ledger.admit(mail, wanting: ["photo"], at: Self.start)
        _ = ledger.see([mail], at: Self.start + direction * 86_400)
        _ = ledger.see([], at: Self.start + direction * 2.5 * 86_400)
        #expect(ledger.standing(of: mail) == .started)
        _ = ledger.see([], at: Self.start + direction * 4.5 * 86_400)
        #expect(ledger.standing(of: mail) == .finished)
    }

    @Test func imagesLeftOutOfAMessageAreNeverAddedBack() {
        var ledger = MailLedger()
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        ledger.admit(mail, wanting: ["first", "second"], at: Self.start)
        ledger.admit(mail, wanting: ["second", "third"], at: Self.start)
        ledger.admit(mail, wanting: ["first", "second", "third"], at: Self.start)
        #expect(["first", "second", "third"].map { ledger.wants($0, for: mail) } == [false, true, false])
    }

    @Test func oldRequestsAreForgottenAfterADay() {
        var ledger = MailLedger()
        ledger.claim(["photo"], at: Self.start)
        ledger.resolve("photo", as: .missing, at: Self.start, retries: [])
        let changes = [86_000.0, 86_401, 86_402].map { ledger.see([], at: Self.start + $0) }
        #expect(changes == [false, true, false])
    }

    @Test func aPolicyChangeDoesNotSkipTheWaitAfterAnUnsentRequest() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let relay = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            await Task { for await _ in gate.stream { break } }.value
        }
        relay.online.withLock { $0 = false }
        let account = images(relay, schedule: FetchSchedule(roundSize: 1, retries: [.seconds(30)]))
        let mail = ImageFixture.message(1, [source(1)])
        let thread = try ImageFixture.thread(mail)
        await account.sync([thread])
        for await _ in started.stream { break }
        account.recognize(recipients: ["new@example.org"])
        gate.continuation.finish()
        await account.settle()
        #expect(await account.report(for: mail)?.progress == .retrying)
        var attempts: [Int] = []
        for wait in [0.0, 29, 2, 60, 86_401] {
            clock.advance(wait)
            await account.sync([thread])
            await account.settle()
            attempts.append(relay.fetched.count)
        }
        #expect(attempts == [1, 1, 2, 2, 2])
    }

    @Test(arguments: [false, true]) func aSyncDuringAnInterruptedSaveIsNotStranded(failing: Bool) async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.refuses.withLock { $0 = true }
        let shelf = ImageShelf(
            protection: .background, policy: ImagePolicy(recipients: []), index: ImageIndex(), limits: CacheLimits(),
            at: Self.start)
        let storage = InterruptedStorage()
        let dispatcher = ImageDispatcher(
            relay: relay, schedule: FetchSchedule(roundSize: 1), shelf: shelf, storage: storage, now: { Self.start },
            pacing: .released, changed: { _ = shelf.version })
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        let image = try #require(RemoteImage(source(1)))
        func sync() async {
            let epoch = shelf.epoch
            let new = shelf.reserve(["photo"], for: mail, at: Self.start, limit: 64, epoch: epoch)
            await dispatcher.enqueue(new.map { (name: $0, image: image) }, epoch: epoch)
            await dispatcher.resume(epoch: epoch)
        }
        await sync()
        storage.interrupt { [weak storage] in
            storage?.interrupt(nil)
            shelf.recognize(ImagePolicy(recipients: ["new@example.org"]))
            _ = shelf.reserve(["photo"], for: mail, at: Self.start, limit: 64, epoch: shelf.epoch)
            if failing { throw CocoaError(.fileWriteOutOfSpace) }
        }
        await dispatcher.releaseRound()
        await dispatcher.settle()
        #expect(relay.fetched.isEmpty)
        await sync()
        await dispatcher.releaseRound()
        await dispatcher.settle()
        #expect(relay.fetched == [source(1)])
        #expect(shelf.standing(of: mail) == .finished)
    }

    @Test(.timeLimit(.minutes(1))) func anAddressLearnedJustBeforeSendingIsHeldBack() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let changes = Mutex<(@Sendable () -> Void)?>(nil)
        let account = PrivateImages(
            recipients: [], relay: relay, schedule: FetchSchedule(roundSize: 2),
            now: {
                changes.withLock { $0 }?()
                return Self.start
            }, pacing: .released)
        let address = "reader@example.org"
        let mail = ImageFixture.message(1, ["https://images.example/\(address)/card.png", source(1)])
        let thread = try ImageFixture.thread(mail)
        await account.sync([thread])
        changes.withLock { $0 = { [weak account] in account?.recognize(recipients: [address]) } }
        await account.releaseRound()
        await account.settle()
        changes.withLock { $0 = nil }
        #expect(relay.fetched.isEmpty)
        await account.sync([thread])
        await account.releaseRound()
        await account.settle()
        #expect(relay.fetched == [source(1)])
        #expect(await account.report(for: mail)?.summary.personal == 1)
    }

    @Test func learningAtOnceKeepsTheLimit() async {
        let shelf = ImageShelf(
            protection: .background, policy: ImagePolicy(recipients: []), index: ImageIndex(), limits: CacheLimits(),
            at: Self.start)
        await withTaskGroup { group in
            for part in 0..<3 {
                group.addTask {
                    shelf.learn(Set((0..<ImageShelf.addressLimit).map { "\(part).\($0)@example.org" }))
                }
            }
        }
        #expect(shelf.snapshot.index.addresses.count == ImageShelf.addressLimit)
    }

    @Test func longAddressesAreCheckedQuickly() throws {
        let policy = ImagePolicy(recipients: (0..<ImageShelf.addressLimit).map { "reader+\($0)@example.org" })
        let sources = (0..<63).map { "https://images.example/\($0)/" + String(repeating: "reader+", count: 550) }
        let html = try ImageFixture.html(sources + ["https://images.example/a/READER%2B1023@example.org.png"])
        let clock = ContinuousClock()
        var decisions: [ImageDecision] = []
        let elapsed = clock.measure { decisions = policy.decisions(for: html).map(\.value) }
        #expect(decisions.count { $0 == .personal } == 1)
        #expect(decisions.count { $0 == .fetch } == 63)
        #expect(elapsed < .seconds(15))
    }

    @Test func mailThatArrivesSoonAfterAFailureNeverAsksForThatImage() {
        var ledger = MailLedger()
        ledger.claim(["failed"], at: Self.start)
        ledger.resolve("failed", as: .missing, at: Self.start, retries: [])
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        ledger.admit(mail, wanting: ["failed", "new"], at: Self.start + 60)
        ledger.admit(mail, wanting: ["failed", "new"], at: Self.start + 2 * 86_400)
        #expect(["failed", "new"].map { ledger.wants($0, for: mail) } == [false, true])
    }

    @Test(arguments: [nil, FetchOutcome.missing, .stored(1), .unsent]) func mailThatMeetsARequestSharesItsResult(
        outcome: FetchOutcome?
    ) {
        var ledger = MailLedger()
        let mail = ["first", "second"].map { MailLedger.Arrival(token: $0, date: Self.start) }
        ledger.admit(mail[0], wanting: ["photo"], at: Self.start)
        ledger.claim(["photo"], at: Self.start)
        ledger.admit(mail[1], wanting: ["photo", "other"], at: Self.start)
        ledger.clearQueue()
        #expect(!ledger.isReady("photo", at: Self.start))
        if let outcome {
            ledger.resolve("photo", as: outcome, at: Self.start, retries: [.seconds(30)])
        } else {
            ledger.unclaim(["photo"])
        }
        let isWanted = outcome == nil || outcome == .unsent
        #expect(mail.map { ledger.wants("photo", for: $0) } == [isWanted, isWanted])
        #expect(ledger.isReady("photo", at: Self.start) == (outcome == nil || outcome == .stored(1)))
        #expect(ledger.isReady("photo", at: Self.start + 30) == (outcome != .missing))
        #expect(ledger.wants("other", for: mail[1]))
    }

    @Test(arguments: [false, true]) func aFinalResultSurvivesAnotherMessagesRequest(savesFail: Bool) throws {
        var ledger = MailLedger()
        let first = MailLedger.Arrival(token: "first", date: Self.start)
        let second = MailLedger.Arrival(token: "second", date: Self.start)
        ledger.admit(second, wanting: ["photo", "other"], at: Self.start)
        ledger.claim(["photo", "other"], at: Self.start)
        ledger.resolve("photo", as: .missing, at: Self.start, retries: [.seconds(30)])
        ledger.resolve("other", as: .unsent, at: Self.start, retries: [.seconds(30)])
        let later = Self.start + 86_401
        _ = ledger.see([first, second], at: later)
        ledger.admit(first, wanting: ["photo"], at: later)
        ledger.claim(["photo"], at: later)
        ledger.admit(second, wanting: ["photo", "other"], at: later)
        if savesFail {
            ledger.unclaim(["photo"])
            ledger.claim(["photo"], at: later)
        }
        ledger.resolve("photo", as: .unsent, at: later, retries: [.seconds(30)])
        ledger = try JSONDecoder().decode(MailLedger.self, from: JSONEncoder().encode(ledger))
        #expect(ledger.wants("photo", for: first))
        #expect(!ledger.wants("photo", for: second))
        #expect(ledger.wants("other", for: second))
    }

    @Test func aRequestCutShortByQuittingIsFinal() throws {
        var ledger = MailLedger()
        let mail = ["first", "second"].map { MailLedger.Arrival(token: $0, date: Self.start) }
        ledger.admit(mail[0], wanting: ["photo", "other"], at: Self.start)
        ledger.claim(["photo"], at: Self.start)
        ledger.admit(mail[1], wanting: ["photo", "other"], at: Self.start)
        ledger = try JSONDecoder().decode(MailLedger.self, from: JSONEncoder().encode(ledger))
        ledger.reopen()
        #expect(mail.map { ledger.wants("photo", for: $0) } == [false, false])
        #expect(mail.map { ledger.wants("other", for: $0) } == [true, true])
    }

    @Test func eachImageHasItsOwnRetries() {
        var ledger = MailLedger()
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        let retries: [Duration] = [.seconds(30), .seconds(60)]
        ledger.admit(mail, wanting: ["early", "late", "last"], at: Self.start)
        for (now, wait) in [(Self.start, 30.0), (Self.start + 1_000, 60)] {
            ledger.claim(["early"], at: now)
            ledger.resolve("early", as: .unsent, at: now, retries: retries)
            ledger.claim(["late"], at: now + 20)
            ledger.resolve("late", as: .unsent, at: now + 20, retries: retries)
            let waits = [("early", now + wait), ("late", now + 20 + wait)]
            for (name, date) in waits {
                #expect([-1.0, 0].map { ledger.isReady(name, at: date + $0) } == [false, true])
            }
        }
        ledger.claim(["early"], at: Self.start + 2_000)
        ledger.resolve("early", as: .unsent, at: Self.start + 2_000, retries: retries)
        #expect(["early", "late", "last"].map { ledger.wants($0, for: mail) } == [false, true, true])
    }

    @Test func movingTheClockBackNeverShortensARetry() {
        var ledger = MailLedger()
        let mail = MailLedger.Arrival(token: "mail", date: Self.start - 90 * 86_400)
        ledger.admit(mail, wanting: ["photo"], at: Self.start)
        ledger.claim(["photo"], at: Self.start)
        ledger.resolve("photo", as: .unsent, at: Self.start, retries: [.seconds(21_600)])
        _ = ledger.see([mail], at: Self.start - 68_400)
        #expect(!ledger.isDue(mail, at: Self.start - 68_400))
        #expect(ledger.standing(of: mail) == .retrying)
        _ = ledger.see([mail], at: Self.start - 3 * 86_400)
        #expect(ledger.standing(of: mail) == .finished)
    }

    @Test func movingTheClockBackLeavesARequestInFlightAlone() {
        var ledger = MailLedger()
        ledger.claim(["photo"], at: Self.start)
        ledger.resolve("photo", as: .unsent, at: Self.start, retries: [.seconds(30)])
        ledger.claim(["photo"], at: Self.start + 30)
        _ = ledger.see([], at: Self.start - 3 * 86_400)
        #expect(!ledger.isReady("photo", at: Self.start - 3 * 86_400))
    }

    @Test(arguments: [-5.0, 5]) func aSmallClockCorrectionKeepsOldMailOut(turnedOn: Double) {
        var ledger = MailLedger()
        ledger.start(after: [], since: Self.start, at: Self.start + turnedOn)
        _ = ledger.see([], at: Self.start - 5)
        #expect(!ledger.isDue(MailLedger.Arrival(token: "early", date: Self.start - 2), at: Self.start + 9))
        #expect(ledger.isDue(MailLedger.Arrival(token: "late", date: Self.start + 1), at: Self.start + 9))
    }

    @Test(arguments: [false, true]) func imagesThatNeverGotATurnOutliveAnOutage(reopening: Bool) throws {
        let (images, retries) = ((1...5).map { "\($0)" }, FetchSchedule().retries)
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        var (index, now) = (ImageIndex(), Self.start)
        var shelf = ImageShelf(
            protection: .background, policy: ImagePolicy(recipients: []), index: index, limits: CacheLimits(), at: now)
        for wait in [901.0, 3_601, 21_601, 86_401] {
            _ = shelf.due([mail], at: now, epoch: shelf.epoch)
            _ = shelf.reserve(images, for: mail, at: now, limit: 64, epoch: shelf.epoch)
            let round = Set(images.prefix(4))
            #expect(shelf.claim(round, at: now, epoch: shelf.epoch))
            _ = shelf.record(round.map { ($0, .unsent) }, at: now, retries: retries, era: shelf.era)
            if reopening {
                index = try JSONDecoder().decode(ImageIndex.self, from: JSONEncoder().encode(shelf.snapshot.index))
                shelf = ImageShelf(
                    protection: .background, policy: ImagePolicy(recipients: []), index: index, limits: CacheLimits(),
                    at: now)
            } else {
                shelf.recognize(ImagePolicy(recipients: ["reader+\(wait)@example.org"]))
            }
            now += wait
        }
        #expect(shelf.due([mail], at: now, epoch: shelf.epoch) == ["mail"])
        #expect(shelf.reserve(images, for: mail, at: now, limit: 64, epoch: shelf.epoch) == ["5"])
    }

    @Test(arguments: [false, true]) func mailThatMeetsARequestKeepsItsResultAfterAPolicyChange(online: Bool)
        async throws
    {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let relay = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            await Task { for await _ in gate.stream { break } }.value
        }
        relay.refuses.withLock { $0 = true }
        relay.online.withLock { $0 = online }
        let account = images(relay, schedule: FetchSchedule(roundSize: 1))
        let first = try ImageFixture.thread(ImageFixture.message(1, [source(1)], date: Self.start))
        let second = try ImageFixture.thread(ImageFixture.message(2, [source(1)], date: Self.start))
        await account.sync([first])
        for await _ in started.stream { break }
        await account.sync([first, second])
        account.recognize(recipients: ["new@example.org"])
        gate.continuation.finish()
        await account.settle()
        for wait in [1.0, online ? 86_401 : 800] {
            clock.advance(wait)
            await account.sync([second])
            await account.settle()
        }
        #expect(relay.fetched == [source(1)])
    }

    @Test func aFullQueueStillKeepsRecentFailuresOut() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.refuses.withLock { $0 = true }
        let account = images(relay, schedule: FetchSchedule(roundSize: 64, pendingLimit: 64))
        let failed = try ImageFixture.thread(ImageFixture.message(1, [source(100)], date: Self.start))
        let busy = try ImageFixture.thread(ImageFixture.message(2, (0..<64).map(source), date: Self.start))
        let late = try ImageFixture.thread(ImageFixture.message(3, [source(100), source(101)], date: Self.start))
        await account.sync([failed])
        await account.settle()
        await account.sync([busy, late])
        await account.settle()
        clock.advance(86_401)
        await account.sync([late])
        await account.settle()
        #expect([100, 101].map { index in relay.fetched.count { $0 == source(index) } } == [1, 1])
    }

    @Test func finishedImagesDoNotTakeUpTheQueue() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = PrivateImages(
            recipients: [], relay: relay,
            schedule: FetchSchedule(roundSize: 64, pendingLimit: 64, retries: [.seconds(30)]),
            now: { [clock] in clock.now }, pacing: .released)
        relay.refuses.withLock { $0 = true }
        relay.failing.withLock { $0 = [source(63)] }
        let mail = ImageFixture.message(1, (0..<64).map(source))
        let thread = try ImageFixture.thread(mail)
        await account.sync([thread])
        await account.releaseRound()
        await account.settle()
        #expect(await account.report(for: mail)?.progress == .retrying)
        relay.failing.withLock { $0 = [] }
        clock.advance(31)
        await account.sync([try ImageFixture.thread(ImageFixture.message(2, [source(100)])), thread])
        await account.releaseRound()
        await account.settle()
        #expect(await account.report(for: mail)?.progress == .finished)
        #expect(relay.fetched.count { $0 == source(63) } == 2)
    }

    @Test(.timeLimit(.minutes(1))) func anUnsentImageIsTriedAgainAfterAPolicyChange() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let relay = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            await Task { for await _ in gate.stream { break } }.value
        }
        relay.online.withLock { $0 = false }
        let account = images(relay, schedule: FetchSchedule(roundSize: 1, retries: [.zero]))
        let thread = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        await account.sync([thread])
        for await _ in started.stream { break }
        account.recognize(recipients: ["new@example.org"])
        await account.sync([thread])
        #expect(await account.summary(for: try ImageFixture.html(source(1))).waiting == 1)
        gate.continuation.finish()
        await account.settle()
        relay.online.withLock { $0 = true }
        for _ in 0..<3 {
            await account.sync([thread])
            await account.settle()
        }
        #expect(relay.fetched == [source(1), source(1)])
        #expect(await account.open([source(1)], inline: [:]).count == 1)
    }

    @Test(arguments: [false, true]) func anAliasAddedDuringASaveStopsTheRound(failing: Bool) async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.refuses.withLock { $0 = true }
        let shelf = ImageShelf(
            protection: .background, policy: ImagePolicy(recipients: []), index: ImageIndex(), limits: CacheLimits(),
            at: Self.start)
        let storage = InterruptedStorage()
        let dispatcher = ImageDispatcher(
            relay: relay, schedule: FetchSchedule(), shelf: shelf, storage: storage, now: { Self.start },
            pacing: .released, changed: { _ = shelf.version })
        let mail = MailLedger.Arrival(token: "mail", date: Self.start)
        let image = try #require(RemoteImage(source(1)))
        for changes in [true, false] {
            let epoch = shelf.epoch
            let new = shelf.reserve(["photo"], for: mail, at: Self.start, limit: 64, epoch: epoch)
            #expect(new == ["photo"])
            await dispatcher.enqueue(new.map { (name: $0, image: image) }, epoch: epoch)
            await dispatcher.resume(epoch: epoch)
            if changes {
                storage.interrupt {
                    shelf.recognize(ImagePolicy(recipients: ["new@example.org"]))
                    if failing { throw CocoaError(.fileWriteOutOfSpace) }
                }
            }
            await dispatcher.releaseRound()
            await dispatcher.settle()
            storage.interrupt(nil)
            #expect(relay.count == (failing ? 0 : 4) + (changes ? 0 : 4))
        }
        #expect(relay.fetched == [source(1)])
        #expect(shelf.standing(of: mail) == .finished)
        #expect(shelf.states(for: ["photo"], at: Self.start) == [.missing])
    }

    @Test func aRepeatedDeliveryWaitsADayAfterAFailure() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.online.withLock { $0 = false }
        relay.failure.withLock { $0 = URLError(.networkConnectionLost) }
        let account = images(relay)
        var attempts: [Int] = []
        for wait in [0.0, 0, 86_000, 401] {
            clock.advance(wait)
            await account.receive(try ImageFixture.html(source(1)))
            await account.settle()
            attempts.append(relay.fetched.count)
        }
        #expect(attempts == [1, 1, 1, 2])
    }

    @Test(.timeLimit(.minutes(1))) func anAbandonedAccountSendsNothing() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let isDue = Mutex(false)
        let isSending = Mutex(false)
        let released = Mutex(false)
        var account: PrivateImages? = PrivateImages(
            recipients: [], relay: relay, schedule: FetchSchedule(roundSize: 1),
            now: {
                guard isDue.withLock({ $0 }) else { return Self.start }
                isSending.withLock { $0 = true }
                let deadline = ContinuousClock.now + .seconds(5)
                while !released.withLock({ $0 }), ContinuousClock.now < deadline { usleep(1_000) }
                return Self.start
            }, pacing: .timed { _, _ in isDue.withLock { $0 = true } })
        await account?.receive(try ImageFixture.html(source(1)))
        while !isSending.withLock({ $0 }) { await Task.yield() }
        account = nil
        released.withLock { $0 = true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(relay.isIdle)
    }

    @Test(.timeLimit(.minutes(1))) func haltingStopsWorkThatIsAlreadyDue() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = PrivateImages(recipients: [], relay: relay, pacing: .released)
        let mail = try ImageFixture.thread(ImageFixture.message(1, [source(1)]))
        await account.sync([mail])
        account.halt()
        await account.releaseRound()
        await account.settle()
        await account.sync([mail])
        await account.releaseRound()
        await account.settle()
        #expect(relay.isIdle)
    }

    @Test func closingIsFinal() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let account = images(relay)
        await account.close()
        await account.sync([try ImageFixture.thread(ImageFixture.message(1, [source(1)]))])
        await account.receive(try ImageFixture.html(source(1)))
        await account.settle()
        #expect(relay.isIdle)
        for await _ in account.changes { continue }
    }
}
