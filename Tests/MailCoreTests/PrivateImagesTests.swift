import Foundation
@_spi(Pacing) @testable import MailCore
import Synchronization
import Testing

private enum Reading {
    @TaskLocal static var active = false
}

struct PrivateImagesTests {
    private static let hero = "https://images.example/hero.png"

    private func images(
        _ network: FakeRelay, recipient: String = "reader@example.org", protection: Protection = .background,
        limits: CacheLimits = CacheLimits(), now: @escaping @Sendable () -> Date = { .now },
        pause: @escaping PrivateImages.Pause = { _, _ in await Task.yield() }
    ) -> PrivateImages {
        PrivateImages(
            recipients: [recipient], relay: network, protection: protection, limits: limits, now: now,
            pacing: .timed(pause))
    }

    @Test func fetchesOnArrivalAndNeverBecauseSomeoneOpened() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let mail = try ImageFixture.html(Self.hero)
        let account = images(network)
        #expect(await account.open(mail.images, inline: [:]).isEmpty)
        #expect(network.isIdle)
        await account.receive(mail)
        await account.settle()
        #expect(network.fetched == [Self.hero])
        #expect(network.count == 4)
        for _ in 0..<5 { #expect(await account.open(mail.images, inline: [:]).count == 1) }
        await account.receive(mail)
        await account.settle()
        #expect(network.count == 4)
        #expect(await account.summary(for: mail).ready == 1)
    }

    @Test func openingBeforeDuringAndAfterFetchingLeavesTheSameTraffic() async throws {
        let picture = try ImageFixture.picture()
        let mail = try ImageFixture.html(Self.hero, "https://images.example/second.png")
        func traffic(reading: Bool) async -> [String] {
            let network = FakeRelay(image: picture)
            let gate = AsyncStream<Void>.makeStream()
            let account = images(network, pause: { _, _ in for await _ in gate.stream { return } })
            await account.receive(mail)
            if reading {
                #expect(await account.open(mail.images, inline: [:]).isEmpty)
                #expect(await account.summary(for: mail).waiting == 2)
            }
            #expect(network.isIdle)
            gate.continuation.yield()
            if reading { _ = await account.open(mail.images, inline: [:]) }
            await account.settle()
            if reading { #expect(await account.open(mail.images, inline: [:]).count == 2) }
            return network.requests.withLock { $0.map { $0 ?? "cover" }.sorted() }
        }
        #expect(await traffic(reading: true) == traffic(reading: false))
    }

    @Test func suppressesTrackersAndHoldsImagesAddressedToTheReader() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let digest = "b58996c504c5638798eb6b511e6f49af"
        let mail = try #require(
            ReaderHTML.prepare(
                """
                <img src="https://images.example/a.png" width="1" height="1">
                <div style="display:none"><img src="https://images.example/b.png"></div>
                <img src="https://images.example/c.png" style="width:1px; height:1px">
                <img src="https://images.example/wf/open?upn=123" width="600" height="20">
                <img src="https://images.example/banner.png?email=someone">
                <img src="https://images.example/for/reader%40example.org/card.png">
                <img src="https://images.example/avatar/\(digest).png">
                <img src="https://images.example/d.png" width="600" height="300">
                """))
        #expect(mail.invisibleImages == [0, 1, 2])
        let account = images(network, recipient: "user@example.com")
        await account.receive(mail)
        await account.settle()
        let summary = await account.summary(for: mail)
        #expect(summary.trackers == 4)
        #expect(summary.personal == 2)
        #expect(
            network.fetched.sorted() == [
                "https://images.example/d.png", "https://images.example/for/reader%40example.org/card.png",
            ])
    }

    @Test func strictProtectionMakesNoRequestsAndKeepsEmbeddedImages() async throws {
        let picture = try ImageFixture.picture()
        let network = FakeRelay(image: picture)
        let mail = try ImageFixture.html(Self.hero, "cid:logo")
        let account = images(network, protection: .strict)
        await account.receive(mail)
        await account.settle()
        #expect(await account.open(mail.images, inline: ["cid:logo": picture]).keys.sorted() == [1])
        #expect(network.isIdle)
    }

    @Test func switchingToStrictDropsWaitingWorkAndLateResponses() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let network = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            for await _ in gate.stream { break }
        }
        let account = images(network)
        let mail = try ImageFixture.html(Self.hero)
        await account.receive(mail)
        for await _ in started.stream { break }
        await account.protect(.strict)
        gate.continuation.finish()
        await account.protect(.background)
        await account.settle()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await account.open(mail.images, inline: [:]).isEmpty)
        #expect(await account.summary(for: mail).unavailable == 1)
    }

    @Test func failuresStayClosedAndAreNotRetriedByOpening() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let mail = try ImageFixture.html(Self.hero)
        let clock = FakeClock(.now)
        let account = images(network, now: { clock.now })
        network.online.withLock { $0 = false }
        await account.receive(mail)
        await account.settle()
        let attempts = network.count
        for _ in 0..<3 { #expect(await account.open(mail.images, inline: [:]).isEmpty) }
        #expect(network.count == attempts)
        #expect(await account.summary(for: mail).unavailable == 1)
        network.online.withLock { $0 = true }
        network.refuses.withLock { $0 = true }
        await account.receive(mail)
        await account.settle()
        #expect(await account.open(mail.images, inline: [:]).isEmpty)
        network.refuses.withLock { $0 = false }
        for shown in [0, 1] {
            await account.receive(mail)
            await account.settle()
            #expect(await account.open(mail.images, inline: [:]).count == shown)
            clock.advance(86_401)
        }
    }

    @Test func rejectsRepliesThatAreNotImages() async throws {
        let network = FakeRelay(image: Data("<svg onload=alert(1)>".utf8))
        let mail = try ImageFixture.html(Self.hero)
        let account = images(network)
        await account.receive(mail)
        await account.settle()
        #expect(network.fetched == [Self.hero])
        #expect(await account.summary(for: mail).ready == 0)
        #expect(await account.open(mail.images, inline: [:]).isEmpty)
    }

    @Test func accountsShareNeitherImagesNorRequests() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let mail = try ImageFixture.html(Self.hero)
        let work = images(network)
        let personal = images(network, recipient: "home@example.org")
        await work.receive(mail)
        await work.settle()
        #expect(await personal.open(mail.images, inline: [:]).isEmpty)
        await personal.receive(mail)
        await personal.settle()
        #expect(network.fetched == [Self.hero, Self.hero])
        await work.erase()
        #expect(await work.open(mail.images, inline: [:]).isEmpty)
        #expect(await personal.open(mail.images, inline: [:]).count == 1)
    }

    @Test func readingNeverChangesWhichImagesTheCacheKeeps() async throws {
        let picture = try ImageFixture.picture()
        let sources = (0..<3).map { "https://images.example/\($0).png" }
        func kept(reading: Bool) async throws -> [Bool] {
            let network = FakeRelay(image: picture)
            let account = images(network, limits: CacheLimits(bytes: picture.count * 2 + 1))
            for source in sources {
                await account.receive(try ImageFixture.html(source))
                await account.settle()
                if reading { _ = await account.open(try ImageFixture.html(sources[0]).images, inline: [:]) }
            }
            var kept: [Bool] = []
            for source in sources {
                kept.append(await account.open(try ImageFixture.html(source).images, inline: [:]).count == 1)
            }
            return kept
        }
        #expect(try await kept(reading: false) == [false, true, true])
        #expect(try await kept(reading: true) == [false, true, true])
    }

    @Test func forgetsImagesAfterTheirLifetime() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let clock = Mutex(Date(timeIntervalSince1970: 1_798_126_437))
        let account = images(network, limits: CacheLimits(lifetime: 60), now: { clock.withLock { $0 } })
        let mail = try ImageFixture.html(Self.hero)
        await account.receive(mail)
        await account.settle()
        clock.withLock { $0 += 59 }
        #expect(await account.open(mail.images, inline: [:]).count == 1)
        clock.withLock { $0 += 2 }
        #expect(await account.open(mail.images, inline: [:]).isEmpty)
        #expect(network.fetched.count == 1)
    }

    @Test func everyRoundCarriesTheSameNumberOfRequests() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let account = images(network)
        let sources = (0..<5).map { "<img src=\"https://images.example/\($0).png\">" }.joined()
        await account.receive(try #require(ReaderHTML.prepare(sources)))
        await account.settle()
        #expect(network.count == 8)
        #expect(network.fetched.count == 5)
    }

    @Test func readingNeverHoldsUpAScheduledRound() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let mail = try ImageFixture.html(Self.hero)
        let gate = AsyncStream<Void>.makeStream()
        let stalled = Mutex(0)
        let late = Mutex(0)
        let sent: @Sendable () -> Bool = { network.count == 4 }
        let account = images(
            network,
            now: {
                guard Reading.active else { return .now }
                stalled.withLock { $0 += 1 }
                let deadline = ContinuousClock.now + .seconds(20)
                while !sent(), ContinuousClock.now < deadline { usleep(1_000) }
                if !sent() { late.withLock { $0 += 1 } }
                return .now
            }, pause: { _, _ in for await _ in gate.stream { return } })
        await account.receive(mail)
        async let opened = Reading.$active.withValue(true) { await account.open(mail.images, inline: [:]) }
        async let summary = Reading.$active.withValue(true) { await account.summary(for: mail) }
        while stalled.withLock({ $0 }) < 2 { await Task.yield() }
        gate.continuation.yield()
        _ = await (opened, summary)
        #expect(sent())
        #expect(late.withLock { $0 } == 0)
    }

    @Test func oversizedAddressesNeverShrinkARound() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let long = "https://images.example/" + String(repeating: "x", count: 5_000) + ".png"
        let mail = try ImageFixture.html(long, Self.hero)
        let account = images(network)
        await account.receive(mail)
        await account.settle()
        #expect(network.fetched == [Self.hero])
        #expect(network.count == 4)
        #expect(await account.summary(for: mail).unavailable == 1)
        await account.receive(try ImageFixture.html(long))
        await account.settle()
        #expect(network.count == 4)
    }

    @Test func anOpenInProgressLosesRemoteImagesWhenProtectionTurnsStrict() async throws {
        let picture = try ImageFixture.picture()
        let network = FakeRelay(image: picture)
        let mail = try ImageFixture.html(Self.hero, "cid:logo")
        let account = images(network)
        await account.receive(mail)
        await account.settle()
        let shown = await account.open(mail.images, inline: ["cid:logo": picture]) { sources, inline, stored in
            let images = await ReaderImages.load(sources, inline: inline, remote: stored)
            #expect(images.count == 2)
            await account.protect(.strict)
            return images
        }
        #expect(shown.keys.sorted() == [1])
        #expect(await account.open(mail.images, inline: [:]).isEmpty)
    }

    @Test(arguments: [
        ("https://images.example/%77f/open?upn=x", ImageDecision.tracker),
        ("https://images.example/%2577f/open?upn=x", .tracker),
        ("https://b58996c504c5638798eb6b511e6f49af.images.example/a.png", .personal),
        ("https://images.example/dXNlckBleGFtcGxlLmNvbQ/a.png", .personal),
        ("https://images.example/a.png?Subscriber_ID=4", .personal),
        ("https://images.example/a.png?subscriber%255Fid=4", .personal),
        ("https://images.example/user%2540example.com/a.png?discount=5%25", .personal),
        ("https://images.example/VXNlckBleGFtcGxlLmNvbQ/a.png", .personal),
        ("https://images.example/a.png", .fetch),
    ])
    func recognizesEncodedTrackersAndRecipients(_ source: String, _ expected: ImageDecision) throws {
        let policy = ImagePolicy(recipients: ["User@example.com"])
        #expect(policy.decisions(for: try ImageFixture.html(source)).map(\.value) == [expected])
    }

    @Test(arguments: [
        ("a@b", "a@b"), ("jos\u{e9}@example.com", "x/JOSE%CC%81@example.com.png"),
        ("jose\u{301}@example.com", "jos%C3%A9@example.com"), ("ab@example.com", "aab@example.com"),
    ])
    func recognizesAddressesHoweverTheyAreWritten(_ address: String, _ path: String) throws {
        let policy = ImagePolicy(recipients: ["aa@example.com", "zz@example.com", address])
        let html = try ImageFixture.html("https://images.example/" + path, "https://images.example/a@")
        #expect(policy.decisions(for: html).filter { $0.value == .personal }.count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func nothingIsSentWhenStrictArrivesJustBeforeSending() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let clockReads = Mutex(0)
        let strict = Mutex(false)
        let account = PrivateImages(
            recipients: ["reader@example.org"], relay: network, schedule: FetchSchedule(roundSize: 1),
            now: {
                let read = clockReads.withLock { count in
                    count += 1
                    return count
                }
                let deadline = ContinuousClock.now + .seconds(5)
                while read == 2, !strict.withLock({ $0 }), ContinuousClock.now < deadline { usleep(1_000) }
                return .now
            }, pacing: .timed { _, _ in await Task.yield() })
        await account.receive(try ImageFixture.html(Self.hero))
        while clockReads.withLock({ $0 }) < 2 { await Task.yield() }
        await account.protect(.strict)
        strict.withLock { $0 = true }
        for _ in 0..<200 { await Task.yield() }
        await account.close()
        #expect(network.isIdle)
    }

    @Test(.timeLimit(.minutes(1))) func mailReceivedAcrossASettingsChangeIsNeverFetched() async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let reads = Mutex(0)
        let changed = Mutex(false)
        let account = images(
            network, protection: .strict,
            now: {
                reads.withLock { $0 += 1 }
                let deadline = ContinuousClock.now + .seconds(5)
                while !changed.withLock({ $0 }), ContinuousClock.now < deadline { usleep(1_000) }
                return .now
            })
        let mail = try ImageFixture.html(Self.hero)
        async let received: Void = account.receive(mail)
        while reads.withLock({ $0 }) == 0 { await Task.yield() }
        await account.protect(.background)
        changed.withLock { $0 = true }
        await received
        await account.settle()
        #expect(network.isIdle)
        await account.receive(mail)
        await account.settle()
        #expect(network.fetched == [Self.hero])
    }

    @Test(.timeLimit(.minutes(1))) func releasesSendOneQueuedRoundEach() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let network = held(try ImageFixture.picture(), gate: gate.stream, started: started.continuation)
        let account = PrivateImages(recipients: ["reader@example.org"], relay: network, pacing: .released)
        let queued = (1...9).map { "https://images.example/\($0).png" }
        let later = try ImageFixture.html("https://images.example/later.png")
        await account.receive(try ImageFixture.html(queued))
        await account.settle()
        #expect(network.isIdle)
        await account.releaseRound()
        for await _ in started.stream { break }
        for _ in 0..<2 { await account.releaseRound() }
        await account.receive(later)
        gate.continuation.finish()
        await account.settle()
        #expect(network.fetched.sorted() == queued)
        #expect(network.count == 12)
        #expect(await account.summary(for: later).waiting == 1)
    }

    @Test(.timeLimit(.minutes(1))) func anExtraReleaseNeverReachesLaterMail() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let network = held(try ImageFixture.picture(), gate: gate.stream, started: started.continuation)
        let account = PrivateImages(recipients: ["reader@example.org"], relay: network, pacing: .released)
        let later = "https://images.example/later.png"
        await account.receive(try ImageFixture.html(Self.hero))
        await account.releaseRound()
        for await _ in started.stream { break }
        await account.releaseRound()
        await account.receive(try ImageFixture.html(later))
        gate.continuation.finish()
        await account.settle()
        #expect(network.fetched == [Self.hero])
        #expect(network.count == 4)
        #expect(await account.summary(for: try ImageFixture.html(later)).waiting == 1)
        await account.releaseRound()
        await account.settle()
        #expect(network.fetched == [Self.hero, later])
    }

    @Test(.timeLimit(.minutes(1))) func aCancelledRoundNeverUsesUpALaterRelease() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let network = held(try ImageFixture.picture(), gate: gate.stream, started: started.continuation)
        let account = PrivateImages(recipients: ["reader@example.org"], relay: network, pacing: .released)
        let mail = try ImageFixture.html(Self.hero)
        let sent = (1...4).map { "https://images.example/\($0).png" }
        await account.receive(try ImageFixture.html(sent + ["https://images.example/released.png"]))
        for _ in 0..<2 { await account.releaseRound() }
        for await _ in started.stream { break }
        await account.receive(try ImageFixture.html("https://images.example/queued.png"))
        await account.protect(.strict)
        await account.protect(.background)
        await account.receive(mail)
        await account.releaseRound()
        gate.continuation.finish()
        await account.settle()
        #expect(await account.summary(for: mail).ready == 1)
        #expect(network.fetched.filter { !sent.contains($0) } == [Self.hero])
    }

    private func held(
        _ image: Data, gate: AsyncStream<Void>, started: AsyncStream<Void>.Continuation
    ) -> FakeRelay {
        FakeRelay(image: image) {
            started.yield()
            for await _ in gate { break }
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [hero, "https://images.example/second.png"])
    func aFailedPauseNeverBlocksLaterMail(_ next: String) async throws {
        let network = FakeRelay(image: try ImageFixture.picture())
        let pauses = Mutex(0)
        let account = images(
            network,
            pause: { _, _ in
                let isFirst = pauses.withLock { count in
                    count += 1
                    return count == 1
                }
                if isFirst { throw CancellationError() }
            })
        await account.receive(try ImageFixture.html(Self.hero))
        await account.settle()
        #expect(network.isIdle)
        await account.receive(try ImageFixture.html(next))
        await account.settle()
        #expect(Set(network.fetched) == [Self.hero, next])
    }
}
