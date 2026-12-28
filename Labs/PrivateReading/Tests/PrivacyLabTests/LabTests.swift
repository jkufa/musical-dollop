import AppKit
import Foundation
@_spi(Pacing) import MailCore
import PrivacyParties
import SwiftUI
import Synchronization
import Testing
import WebKit

@testable import PrivacyLab
@testable import PrivateReading

private final class Anchor {}

private final class Counts: Sendable {
    private let ledger = Mutex(Ledger())

    func record(_ item: Sighting) {
        ledger.withLock { ledger in
            switch item.party {
            case .relay: ledger.relay.append(item)
            case .gateway: ledger.gateway.append(item)
            case .sender: ledger.sender.append(item)
            }
        }
    }

    var current: Ledger { ledger.withLock(\.self) }
}

@MainActor
@Suite(.serialized)
struct LabTests {
    private static let schedule = FetchSchedule(
        delay: .milliseconds(150)...(.milliseconds(600)), spacing: .milliseconds(50)...(.milliseconds(200)))

    private var built: URL {
        Bundle(for: Anchor.self).bundleURL.deletingLastPathComponent().appending(path: "PrivacyLab")
    }

    @Test func theWholeDemoPassesInSeparateSandboxedProcesses() async throws {
        let report = try await Referee.run(executable: built)
        for check in report.checks {
            #expect(check.passed, "\(check.claim): \(check.evidence)")
        }
        #expect(report.checks.count == 15)
        #expect(
            report.exposures.map(\.flags) == [
                [true, false, false, true], [false, false, false, true], [false, true, true, true],
                [false, true, true, true], [false, false, false, true],
            ])
    }

    @Test func theAppReaderShowsCachedImagesWithoutContactingAnyone() async throws {
        let seen = Counts()
        let sender = try await SenderOrigin.start { seen.record($0) }
        let gateway = try await Gateway.start(
            origins: Demo.origins(port: sender.ports[0]), interval: .zero, observe: { seen.record($0) })
        let relay = try await Relay.start(gatewayPort: gateway.port) { seen.record($0) }
        let client = RelayClient(relay: try #require(URL(string: "http://[::1]:\(relay.port)/relay")))
        let images = PrivateImages(
            recipients: [LabModel.account],
            relay: ObliviousRelay(key: gateway.key, transport: { try await client.send($0) }),
            pacing: .timed { _, _ in await Task.yield() })
        let mail = SyntheticMail.newsletter(for: LabModel.account, token: "windowcopy")
        let message = try #require(mail.message(for: LabModel.account))
        let markup = try #require(SyntheticMail.markup(of: message))
        await images.receive(try #require(ReaderHTML.prepare(markup)))
        await images.settle()
        let before = seen.current
        #expect(before.counts == [4, 4, 3])

        for dark in [false, true] {
            let window = HiddenReader(width: 680)
            defer { window.close() }
            window.show(
                ReaderInput(message: message, markup: markup, fontSize: 15), dark: dark,
                services: ReaderServices(
                    open: { url in Issue.record("Unexpected link \(url)") },
                    load: { sources, inline, _ in
                        await images.open(sources, inline: inline)
                    }))
            try await window.wait(
                for: """
                    [...document.images].filter(image => image.naturalWidth === 960).length === 3 &&
                    [...document.images].filter(image => image.naturalWidth === 80).length === 1
                    """)
            window.document.loadRemoteImages()
            try await window.wait(for: "true")
        }
        #expect(seen.current.counts == before.counts)
        await relay.stop()
        await gateway.stop()
        await sender.stop()
    }

    @Test func theWindowSeparatesOpeningStoppingTheRelayAndLoadingDirectly() async throws {
        let model = LabModel(executable: built, schedule: Self.schedule)
        let lab = LabWindow(model: model)
        defer { lab.close() }
        let running = Task { await model.start() }
        func wait(_ step: String, until condition: () async -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while await !condition() {
                try #require(ContinuousClock.now < deadline, "\(step) \(model.phase)")
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        try await wait("fetch") { model.ledger.counts == [4, 4, 4] }
        let letter = try #require(model.messages.first?.id)
        model.open(letter)
        try await wait("cached images") {
            guard model.summary.ready == 3 else { return false }
            return await lab.shownImages() == 4
        }
        #expect(model.summary.trackers == 2)
        try lab.capture("reading")
        model.open(model.messages.last?.id)
        model.open(letter)
        try await wait("reopen") {
            guard model.summary.ready == 3 else { return false }
            return await lab.shownImages() == 4
        }
        #expect(model.opens == 3)
        #expect(model.ledger.counts == [4, 4, 4])

        model.follow(try #require(URL(string: "https://fieldnotes.example/walks?id=3&utm_source=letter")))
        #expect(model.link?.cleaned.absoluteString == "https://fieldnotes.example/walks?id=3")
        model.toggleRelay()
        try await wait("relay stop") { !model.relayRunning && !model.busy }
        model.deliver()
        model.open(try #require(model.messages.first?.id))
        try await wait("failure") { model.summary.unavailable == 1 && model.summary.ready == 2 }
        #expect(model.ledger.counts == [4, 4, 4])
        model.loadDirectly()
        try await wait("direct") { model.ledger.recent.sender.contains { $0.exposes("::1") } }
        #expect(model.ledger.recent.sender.contains { $0.target.hasPrefix("/pixel") })
        try lab.capture("direct")
        model.toggleRelay()
        try await wait("relay restart") { model.relayRunning && !model.busy }
        model.deliver()
        try await wait("recovery") { model.ledger.counts[0] >= 8 }
        model.protect(.strict)
        try await wait("strict") { model.summary.ready == 0 }
        running.cancel()
        await running.value
    }

    @Test func cancellingAsTheFirstMessagesArriveStopsTheLab() async {
        let model = LabModel(executable: built, protection: .strict)
        let running = Task { await model.start() }
        withObservationTracking {
            _ = model.messages
        } onChange: {
            running.cancel()
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            Issue.record("The lab never delivered its first messages.")
            running.cancel()
        }
        defer { timeout.cancel() }
        await running.value
        #expect(running.isCancelled)
        #expect(model.phase == .starting)
        #expect(model.messages.isEmpty)
        #expect(!model.relayRunning)
        await model.stop()
    }

    @Test func reopeningTheLabKeepsStrictProtectionAndStartsClean() async throws {
        let model = LabModel(
            executable: built, schedule: FetchSchedule(delay: .zero...(.zero), spacing: .zero...(.zero)))
        func run(_ work: () async throws -> Void) async throws {
            let running = Task { await model.start() }
            let deadline = ContinuousClock.now + .seconds(20)
            while model.phase != .ready, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(model.phase == .ready)
            try await work()
            running.cancel()
            await running.value
        }
        model.protect(.strict)
        for _ in 0..<2 {
            try await run {
                #expect(model.protection == .strict)
                #expect(model.messages.count == 2)
                try await Task.sleep(for: .milliseconds(900))
                #expect(model.ledger.counts == [0, 0, 0])
                model.open(model.messages.first?.id)
                #expect(model.opens == 1)
                model.loadDirectly()
                #expect(!model.busy)
            }
            #expect(model.messages.isEmpty && model.opens == 0 && model.selection == nil && !model.relayRunning)
        }
        try await run {
            model.deliver()
            model.protect(.background)
            try await Task.sleep(for: .milliseconds(900))
            #expect(model.messages.count == 4 && model.ledger.counts == [0, 0, 0])
        }
        try await run {
            let deadline = ContinuousClock.now + .seconds(10)
            while model.ledger.counts[2] < 4, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(model.ledger.counts[2] == 4)
        }
    }

    @Test func choosingNeverStopsAComparisonThatHasNotStarted() async throws {
        let model = LabModel(
            executable: built, schedule: FetchSchedule(delay: .seconds(50)...(.seconds(50))))
        let running = Task { await model.start() }
        let deadline = ContinuousClock.now + .seconds(20)
        while model.messages.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        model.open(try #require(model.messages.first?.id))
        for final in [Protection.background, .strict] {
            model.loadDirectly()
            #expect(model.busy)
            model.protect(.strict)
            model.protect(final)
            while model.busy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await Task.sleep(for: .milliseconds(900))
        #expect(model.ledger.counts == [0, 0, 0])
        model.protect(.background)
        model.loadDirectly()
        while model.ledger.counts != [0, 0, 5], ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.ledger.counts == [0, 0, 5])
        running.cancel()
        await running.value
    }

    @Test(.timeLimit(.minutes(1))) func releasedRoundsSurviveStrictModeAndNeverCarryOver() async throws {
        let (client, seen) = (ReaderClient(), Counts())
        let relay = try await Relay.start(gatewayPort: 9) { seen.record($0) }
        let account = "reader@example.org"
        let mail = SyntheticMail.newsletter(for: account, token: "first")
        let more = [SyntheticMail.newsletter(for: account, token: "second"), .receipt(for: account, token: "third")]
        func summary(of mail: SyntheticMail) async throws -> ImageSummary {
            try #require(await client.perform(.open(account: account, mail: mail.id)).summary)
        }
        _ = try await client.perform(
            .connect(relayPort: relay.port, keyConfiguration: GatewayIdentity().key.configuration))
        _ = try await client.perform(.deliver(account: account, mail: mail))
        _ = try await client.perform(.protect(account: account, .strict))
        _ = try await client.perform(.protect(account: account, .background))
        _ = try await client.perform(.releaseRound(account: account))
        _ = try await client.perform(.deliver(account: account, mail: mail))
        _ = try await client.perform(.settle(account: account))
        #expect(try await summary(of: mail).waiting == 3)
        #expect(seen.current.relay.isEmpty)
        for item in more { _ = try await client.perform(.deliver(account: account, mail: item)) }
        for _ in 0..<2 { _ = try await client.perform(.releaseRound(account: account)) }
        _ = try await client.perform(.settle(account: account))
        #expect(try await summary(of: mail).unavailable == 3)
        for item in more { #expect(try await summary(of: item).waiting == 0) }
        #expect(seen.current.relay.count == 8)
        await relay.stop()
    }

    @Test func theLabKeepsABoundedHistoryAndFullCounts() {
        func item(_ number: Int) -> Sighting {
            Sighting(
                party: .relay, date: .now, listener: 1, peer: "", method: "POST", target: "\(number)", headers: [:],
                body: Data(), responseStatus: 200, responseBytes: 0)
        }
        var ledger = RunningLedger()
        for number in 0..<200 { ledger.add(Ledger(relay: [item(number)])) }
        #expect(ledger.counts == [200, 0, 0])
        #expect(ledger.recent.relay.map(\.target) == (140..<200).map(String.init))
        let model = LabModel(executable: nil)
        for _ in 0..<30 { model.deliver() }
        #expect(model.messages.count == LabModel.messageLimit)
    }

    @Test func accountsWithJoinableNamesNeverShareMail() async throws {
        let client = ReaderClient()
        let key = GatewayIdentity().key.configuration
        _ = try await client.perform(.connect(relayPort: 9, keyConfiguration: key))
        let mail = SyntheticMail.newsletter(for: "bob@example.org", token: "one")
        let first = SyntheticMail(id: "xmail1", raw: mail.raw)
        _ = try await client.perform(.store(account: "bob@example.org", mail: first))
        #expect(try await client.perform(.open(account: "bob@example.org", mail: "xmail1")).images == 1)
        await #expect(throws: (any Error).self) {
            try await client.perform(.open(account: "bob@example.orgx", mail: "mail1"))
        }
    }

    @Test func theLeakScannerNoticesEveryPlaceASecretCanAppear() {
        func item(
            peer: String = "", target: String = "", headers: [String: String] = [:], body: String = "",
            inner: String? = nil
        ) -> Sighting {
            Sighting(
                party: .relay, date: .now, listener: 1, peer: peer, method: "POST", target: target, headers: headers,
                body: Data(body.utf8), responseStatus: 200, responseBytes: 0,
                decrypted: inner.map { .init(authority: "", path: $0, headers: [:], outcome: "") })
        }
        let secret = "reader@example.org"
        let leaks = [
            item(peer: secret), item(target: "/a?e=reader%40example.org"), item(headers: ["x": "Reader@Example.org"]),
            item(headers: [secret: ""]), item(body: "<\(secret)>"), item(inner: "/\(secret)"),
        ]
        #expect(leaks.allSatisfy { $0.exposes(secret) })
        #expect(!item(target: "/relay").exposes(secret))
    }

    @Test func theRelayMayOnlySeeTheFixedHeaders() async throws {
        let (seen, key) = (Counts(), GatewayIdentity().key)
        let relay = try await Relay.start(gatewayPort: 9) { seen.record($0) }
        let client = RelayClient(relay: try #require(URL(string: "http://[::1]:\(relay.port)/relay")))
        let sealed = try SealedRequest(path: "/a", authority: "images.example", date: .now, key: key)
        await #expect(throws: RelayError.refused) { try await client.send(sealed.body) }
        await relay.stop()
        let real = try #require(seen.current.relay.first)
        func altered(
            method: String = "POST", target: String = "/relay", _ headers: [String: String] = [:],
            hiding secret: String = ""
        ) -> Sighting {
            let body = Data(secret.utf8) + real.body.dropFirst(secret.utf8.count)
            return
                Sighting(
                    party: .relay, date: real.date, listener: real.listener, peer: real.peer, method: method,
                    target: target,
                    headers: real.headers.merging(headers) { $1 }, body: body, responseStatus: 200,
                    responseBytes: real.responseBytes)
        }
        #expect(real.hasOnlyFixedHeaders)
        #expect(altered([:]).hasOnlyFixedHeaders)
        #expect(!altered(["x-path": "/wf/open"]).hasOnlyFixedHeaders)
        #expect(!altered(["user-agent": "Delight/1.0"]).hasOnlyFixedHeaders)
        #expect(!altered(target: "/relay?opened", [:]).hasOnlyFixedHeaders)
        #expect(!altered(method: "PUT", [:]).hasOnlyFixedHeaders)
        let others = Array(repeating: real, count: 11)
        #expect(Referee.relayCheck(others + [real]).passed)
        #expect(!Referee.relayCheck(others + [altered(["x-path": "/wf/open"])]).passed)
        #expect(!Referee.relayCheck(others).passed)
        let secrets = [
            "images.fieldnotes.example", "images.postbox.example", "images.elsewhere.example", "/photo/ridge.png",
            "reader@example.org", "absent@example.org", "outside@example.org", "k7qx2mreader", "p3vn8tabsent",
            "r4wz9toutside", "absent%40example.org",
        ]
        for secret in secrets { #expect(!Referee.relayCheck(others + [altered(hiding: secret)]).passed) }
    }

    @Test func matchingTrafficIncludesTheSealedHeaders() {
        func shape(_ headers: [String: String]) -> [String] {
            let opened = Sighting.Decrypted(authority: "a.example", path: "/", headers: headers, outcome: "fetched")
            let item = Sighting(
                party: .gateway, date: .now, listener: 1, peer: "", method: "POST", target: "/gateway", headers: [:],
                body: Data(), responseStatus: 200, responseBytes: 0, decrypted: opened)
            return Ledger(gateway: [item]).shape(ignoring: [])
        }
        #expect(shape(["date": "one"]) == shape(["date": "two"]))
        #expect(shape(["date": "one"]) != shape(["date": "one", "opened": "yes"]))
        #expect(shape(["host": "a"]) != shape(["host": "b"]))
    }
}

@MainActor
private final class LabWindow {
    private static let snapshots = ProcessInfo.processInfo.environment["PRIVACY_LAB_SNAPSHOTS"]
    private let window: NSWindow

    init(model: LabModel) {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: Self.snapshots == nil ? -4_000 : 0, width: 1_280, height: 820),
            styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PrivacyLab(model: model).frame(width: 1_280, height: 820))
        window.orderBack(nil)
    }

    func shownImages() async -> Int {
        func find(in view: NSView) -> [WKWebView] {
            (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(find)
        }
        guard let web = window.contentView.map(find)?.first, web.alphaValue > 0 else { return 0 }
        let count = try? await web.callAsyncJavaScript(
            "return [...document.images].filter(image => image.naturalWidth > 0).length", contentWorld: .defaultClient)
        return count as? Int ?? 0
    }

    func capture(_ name: String) throws {
        guard let folder = Self.snapshots else { return }
        window.displayIfNeeded()
        let capture = Process()
        capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(folder)/\(name).png"]
        try capture.run()
        capture.waitUntilExit()
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

@MainActor
private final class HiddenReader {
    struct Timeout: Error {}

    let document = ReaderDocument()
    private let window: NSWindow
    private let view: WKWebView

    init(width: CGFloat) {
        _ = NSApplication.shared
        view = document.makeView()
        view.frame = NSRect(x: 0, y: 0, width: width, height: 900)
        window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
    }

    func show(_ input: ReaderInput, dark: Bool, services: ReaderServices) {
        document.show(input, services: services, dark: dark)
    }

    func wait(for condition: String) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            if view.alphaValue > 0, !view.isLoading,
                try await view.callAsyncJavaScript("return \(condition)", contentWorld: .defaultClient) as? Bool == true
            {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Timeout()
    }

    func close() {
        document.detach(view)
        window.contentView = nil
        window.close()
    }
}
