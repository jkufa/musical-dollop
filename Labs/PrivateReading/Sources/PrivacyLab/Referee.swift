import Foundation
import MailCore
import PrivateReading

nonisolated enum Referee {
    private static let reader = "reader@example.org"
    private static let absent = "absent@example.org"
    private static let outside = "outside@example.org"
    private static let tokens = [reader: "k7qx2mreader", absent: "p3vn8tabsent", outside: "r4wz9toutside"]
    private static let secrets =
        [SyntheticMail.newsletterImages, SyntheticMail.receiptImages, SyntheticMail.unapprovedImages]
        + ["photo/", "@example.org", "%40example.org"] + tokens.values
    private static let embeddedImages = 1
    private static let probes = [1, 1, 2]
    private static let totals = [12, 13, 15]
    private static let allowed = [
        [true, false, false, true], [false, false, false, true], [false, true, true, true],
        [false, true, true, true], [false, false, false, true],
    ]
    private static let punctual: TimeInterval = 0.3

    static func run(executable: URL) async throws -> Report {
        let demo = try await Demo.launch(executable: executable)
        do {
            let report = try await examine(demo)
            await demo.stop()
            return report
        } catch {
            await demo.stop()
            throw error
        }
    }

    private static func examine(_ demo: Demo) async throws -> Report {
        let (token, hidden) = (tokens[reader] ?? "", tokens[absent] ?? "")
        let mail = mailbox(reader, token: token)
        let tripwire = try await tripwire(demo)

        let empty = try await demo.ledger()
        try await demo.deliver(mailbox(absent, token: hidden), to: absent)
        let unopenedDelay = try await demo.fetchDelay(for: absent, since: empty)
        try await demo.finishRound(absent)

        let start = try await demo.ledger()
        try await demo.deliver(mail, to: reader)
        let early = try await open([mail[1], mail[0], mail[0], mail[1]], demo: demo)
        let openedDelay = try await demo.fetchDelay(for: reader, since: start)
        let (opened, openings) = try await openings(mail, demo: demo, early: early, start: start)
        let unopened = start.since(empty)

        let gatewayChecks = try await gatewayLimits(demo, captured: opened.relay)
        let strictChecks = try await strict(demo)
        let relayed = try await demo.ledger().relay
        let direct = try await directControl(mail, demo: demo)
        let exposures = exposures(opened, direct: direct, token: token)
        let outageChecks = try await outage(demo, cached: mail[0])
        let checks =
            tripwire + [relayCheck(relayed)] + delivery(opened, direct: direct, token: token) + openings
            + [
                Check(
                    claim: "Mail that’s opened and mail that’s never opened produce matching traffic",
                    passed: opened.shape(ignoring: [token]) == unopened.shape(ignoring: [hidden])
                        && [opened, unopened].allSatisfy { $0.counts == [4, 4, 4] && $0.connections == [4, 4, 4] }
                        && max(unopenedDelay, openedDelay) < punctual,
                    evidence: "\(opened.counts) and \(unopened.counts) requests at relay, gateway and sender, "
                        + "\(milliseconds(openedDelay)) and \(milliseconds(unopenedDelay)) after the round came due"),
                Check(
                    claim: "Each party learned what the design allows and nothing more",
                    passed: exposures.map(\.flags) == allowed, evidence: "The table above matches the expected one"),
            ] + gatewayChecks + strictChecks + outageChecks + links(token: token) + (try await sendLater())
        return Report(checks: checks, exposures: exposures, background: opened, direct: direct)
    }

    private static func mailbox(_ account: String, token: String) -> [SyntheticMail] {
        [SyntheticMail.newsletter(for: account, token: token), SyntheticMail.receipt(for: account, token: token)]
    }

    private static func milliseconds(_ interval: TimeInterval) -> String {
        "\((interval * 1_000).formatted(.number.precision(.fractionLength(0)))) ms"
    }

    private static func tripwire(_ demo: Demo) async throws -> [Check] {
        let relay = demo.relay.ports[0]
        let services = [
            ("127.0.0.1", demo.gateway.ports[0]), ("127.0.0.1", demo.sender.ports[0]), ("::1", demo.sender.ports[1]),
        ]
        let bait =
            (services + [("127.0.0.1", relay)]).map { NetworkAttempt.connect(address: $0.0, port: $0.1) }
            + [.lookUp(name: "probe.localhost")]
        let killed = try await withThrowingTaskGroup(of: Bool.self) { group in
            for attempt in bait { group.addTask { try await demo.killsReader(attempting: attempt) } }
            return try await group.reduce(into: 0) { count, killed in count += killed ? 1 : 0 }
        }
        let answered = (services + [("::1", relay)]).count { LoopbackProbe.connects(to: $0.0, port: $0.1) }
        let noticed = try await demo.ledger { $0.connections == probes }
        return [
            Check(
                claim: "macOS kills a reading process that tries the gateway, the sender or a name lookup",
                passed: killed == bait.count && answered == 4 && noticed.connections == probes
                    && noticed.counts == [0, 0, 0],
                evidence: "\(killed) of \(bait.count) attempts were fatal. Outside the sandbox, \(answered) of 4 ports "
                    + "answer, and the services notice each bare connection")
        ]
    }

    private static func open(_ mail: [SyntheticMail], demo: Demo) async throws -> [Int] {
        var shown: [Int] = []
        for item in mail { shown.append(try await demo.open(item, for: reader).images - embeddedImages) }
        return shown
    }

    private static func openings(
        _ mail: [SyntheticMail], demo: Demo, early: [Int], start: Ledger
    ) async throws -> (Ledger, [Check]) {
        let (letter, receipt) = (mail[0], mail[1])
        try await demo.client(.settle(account: reader))
        let shown = try await open([receipt, letter, letter, receipt, letter], demo: demo)
        let elsewhere = try await demo.reopenWithoutDelivery(letter, for: "other@example.org")
        try await demo.finishRound(reader)
        try await demo.finishRound("other@example.org")
        let all = try await demo.ledger().since(start)
        let checks = [
            Check(
                claim: "Opening early or repeatedly contacts nobody",
                passed: early == [0, 0, 0, 0] && shown == [1, 3, 3, 1, 3] && all.counts == [4, 4, 4]
                    && all.connections == [4, 4, 4],
                evidence: "4 early opens show \(early) remote images, 5 later ones \(shown) from cache. "
                    + "From delivery to the following round, only the 4 scheduled requests"),
            Check(
                claim: "Another account can’t use these cached images",
                passed: elsewhere.images == embeddedImages,
                evidence: "The second account shows \(elsewhere.images - embeddedImages) of 3 images"),
        ]
        return (all, checks)
    }

    static func relayCheck(_ relayed: [Sighting]) -> Check {
        let sizes = Set(relayed.map(\.body.count))
        let replies = Set(relayed.map(\.responseBytes))
        let leaks = secrets.filter { secret in relayed.contains { $0.exposes(secret) } }
        return Check(
            claim: "The relay sees equal-sized sealed requests, never a host, URL or address in your mail",
            passed: leaks.isEmpty && relayed.allSatisfy(\.hasOnlyFixedHeaders) && sizes.count == 1
                && replies.count == 1 && relayed.count == totals[0],
            evidence: "All \(relayed.count) requests have \(sizes.sorted()) bytes, their replies \(replies.sorted()). "
                + "Outside the seal, only the same fixed headers")
    }

    private static func delivery(_ ledger: Ledger, direct: [Sighting], token: String) -> [Check] {
        let named = (ledger.gateway + ledger.sender).filter { $0.exposes("::1") || $0.exposes(reader) }
        let outer = Set(ledger.gateway.flatMap(\.headers.keys))
        let inner = Set(ledger.gateway.compactMap(\.decrypted).flatMap(\.headers.keys))
        let generic = ["accept": "image/*", "accept-language": "en", "user-agent": "ImageGateway/1.0"]
        let (news, post) = (SyntheticMail.newsletterImages, SyntheticMail.receiptImages)
        let expected = [
            "\(news)/photo/ridge.png", "\(news)/photo/harbor.png", "\(news)/photo/meadow.png?c=\(token)",
            "\(post)/photo/van.png",
        ]
        let suppressed = [
            "\(news)/pixel?open=\(token)", "\(news)/wf/open?upn=\(token)",
            "\(post)/photo/greeting.png?email=\(reader.replacing("@", with: "%40"))",
        ]
        let received = addresses(ledger.sender)
        return [
            Check(
                claim: "The gateway and sender never see the reader’s network address, email or client headers",
                passed: named.isEmpty && outer == ["content-length", "content-type", "host"]
                    && inner == ["date", "host"]
                    && ledger.sender.allSatisfy { $0.headers.filter { $0.key != "host" } == generic },
                evidence:
                    "Peers: \(peers(ledger.gateway)) and \(peers(ledger.sender)). Sealed headers: \(inner.sorted())"
            ),
            Check(
                claim: "Known trackers and images addressed to the reader are never requested",
                passed: received == expected.sorted() && addresses(direct) == (expected + suppressed).sorted(),
                evidence: "Sender received exactly the \(received.count) expected images. Direct loading also "
                    + "requested the \(suppressed.count) suppressed ones"),
        ]
    }

    private static func addresses(_ items: [Sighting]) -> [String] {
        items.map { ($0.headers["host"] ?? "") + $0.target }.sorted()
    }

    private static func gatewayLimits(_ demo: Demo, captured: [Sighting]) async throws -> [Check] {
        let before = try await demo.ledger()
        guard let sealed = captured.first?.body else { return [] }
        let replay = try await demo.sendToGateway(sealed)
        let replayed = try await demo.ledger().since(before)
        try await demo.deliver([SyntheticMail.unapproved(for: outside, token: tokens[outside] ?? "")], to: outside)
        try await demo.finishRound(outside)
        let refused = try await demo.ledger().since(before)
        let outcomes = refused.gateway.compactMap(\.decrypted?.outcome)
        return [
            Check(
                claim: "A relay that replays a captured request can’t reach the sender again",
                passed: replayed.gateway.compactMap(\.decrypted?.outcome) == ["replayed"] && replayed.sender.isEmpty
                    && replay == captured.first?.responseBytes,
                evidence: "The gateway refused it with the usual \(replay)-byte reply"),
            Check(
                claim: "The gateway refuses unlisted hosts, and cover requests stop there",
                passed: outcomes.sorted() == ["cover", "cover", "cover", "refused", "replayed"]
                    && refused.sender.isEmpty,
                evidence: "1 image refused, \(outcomes.count { $0 == "cover" }) cover requests, 0 sender requests"),
        ]
    }

    private static func strict(_ demo: Demo) async throws -> [Check] {
        let account = "strict@example.org"
        let mail = SyntheticMail.newsletter(for: account, token: "strictcopy")
        let before = try await demo.ledger()
        _ = try await demo.client(.protect(account: account, .strict))
        try await demo.deliver([mail], to: account)
        let replies = [try await demo.open(mail, for: account), try await demo.open(mail, for: account)]
        try await demo.finishRound(account)
        let after = try await demo.ledger()
        return [
            Check(
                claim: "Strict protection makes no request on delivery, opening or reopening",
                passed: after.counts == before.counts && after.connections == before.connections
                    && replies.allSatisfy { $0.images == embeddedImages },
                evidence: "0 new requests. The embedded logo still appears")
        ]
    }

    private static func outage(_ demo: Demo, cached: SyntheticMail) async throws -> [Check] {
        let account = "offline@example.org"
        let mail = SyntheticMail.newsletter(for: account, token: "offlinecopy")
        let before = try await demo.ledger()
        await demo.relay.stop()
        try await demo.deliver([mail], to: account)
        try await demo.finishRound(account)
        let failed = [try await demo.open(mail, for: account), try await demo.open(mail, for: account)]
        let earlier = try await demo.open(cached, for: reader)
        let after = [try await demo.gateway.observations().count, try await demo.sender.observations().count]
        let connections = await [
            before.connections[0], demo.gateway.process.connections, demo.sender.process.connections,
        ]
        return [
            Check(
                claim: "With the relay down, new images stay missing and nothing falls back to a direct load",
                passed: failed.allSatisfy { $0.images == embeddedImages && $0.summary?.unavailable == 3 }
                    && earlier.images == embeddedImages + 3 && after == Array(before.counts.dropFirst()),
                evidence:
                    "0 gateway and 0 sender requests. \(earlier.images - embeddedImages) earlier images still open"),
            Check(
                claim:
                    "The reader used only the relay, and every connection was a counted request or a test probe",
                passed: before.counts == totals && connections == zip(totals, probes).map(+),
                evidence: "Trying anything else would have killed it. \(connections) connections, "
                    + "\(before.counts) requests and \(probes) test probes"),
        ]
    }

    private static func directControl(_ mail: [SyntheticMail], demo: Demo) async throws -> [Sighting] {
        let port = demo.sender.ports[1]
        let before = try await demo.sender.observations().count
        for item in mail {
            guard let message = item.message(for: reader), let markup = SyntheticMail.markup(of: message),
                let html = ReaderHTML.prepare(markup)
            else { continue }
            _ = await ReaderImages.load(html.images, inline: [:]) { url, _ in
                await DirectLoad.fetch(url, port: port)
            }
        }
        return Array(try await demo.sender.observations().dropFirst(before))
    }

    private static func exposures(_ ledger: Ledger, direct: [Sighting], token: String) -> [Exposure] {
        [
            Exposure("Reader’s network address", "::1", ledger: ledger, direct: direct),
            Exposure("Reader’s email address", reader, ledger: ledger, direct: direct),
            Exposure("Which image host", SyntheticMail.newsletterImages, ledger: ledger, direct: direct),
            Exposure("Image URL unique to this copy", token, ledger: ledger, direct: direct),
            Exposure("Known tracker requested", ledger: ledger, direct: direct) { item in
                ["/pixel?", "/wf/open?"].contains { path in
                    [item.target, item.decrypted?.path ?? ""].contains { $0.hasPrefix(path) }
                }
            },
        ]
    }

    private static func links(token: String) -> [Check] {
        let base = "https://fieldnotes.example"
        let signed = "\(base)/map.pdf?Expires=1800000000&Signature=\(token)&utm_source=letter"
        let unsubscribe = "\(base)/unsubscribe?u=\(token)&utm_source=letter"
        let cleaned = ["\(base)/walks?id=3&utm_source=letter&mc_eid=\(token)", signed, unsubscribe]
            .compactMap(URL.init).map { LinkCleaner.clean($0).absoluteString }
        return [
            Check(
                claim: "Links lose known campaign fields offline. Signed and unsubscribe links stay intact",
                passed: cleaned == ["\(base)/walks?id=3", signed, unsubscribe],
                evidence: cleaned.first ?? "")
        ]
    }

    private static func sendLater() async throws -> [Check] {
        let courier = Courier()
        let timekeeper = Timekeeper()
        let draft = ScheduledDraft(
            sender: reader, recipients: ["ari@example.net"], subject: "Friday plan", text: "See you at noon.")
        let requested = Date.now.addingTimeInterval(3_600)
        let (send, _) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        let (cancelled, secret) = try SendLater.seal(draft, for: requested, courier: courier.publicKey)
        await timekeeper.hold(send)
        await timekeeper.hold(cancelled)
        let held = await timekeeper.held
        let unsealed = SealedSend(
            id: send.id, release: send.release, cancellation: send.cancellation, encapsulatedKey: send.encapsulatedKey,
            ciphertext: try JSONEncoder().encode(draft))
        let hidden = held == [send, cancelled] && !held.contains { reveals(draft, in: $0) }
        let wasCancelled = await timekeeper.cancel(cancelled.id, secret: secret)
        let beforeSlot = await timekeeper.release(at: requested.addingTimeInterval(-60))
        let due = await timekeeper.release(at: send.release)
        for item in due { try await courier.deliver(item, at: send.release) }
        let delivered = await courier.simulatedDeliveries
        return [
            Check(
                claim:
                    "Simulated Send Later: the timekeeper holds a time and sealed bytes. The courier opens it once due",
                passed: hidden && reveals(draft, in: unsealed) && wasCancelled && beforeSlot.isEmpty && due == [send]
                    && delivered == [draft],
                evidence: "In-process simulation. \(send.ciphertext.count) sealed bytes held, 1 released, 1 cancelled")
        ]
    }

    private static func reveals(_ draft: ScheduledDraft, in send: SealedSend) -> Bool {
        let secrets = ([draft.sender, draft.subject, draft.text] + draft.recipients).map { Data($0.utf8) }
        let fields = [send.ciphertext, send.encapsulatedKey, send.cancellation]
        return secrets.contains { secret in fields.contains { $0.range(of: secret) != nil } }
    }

    private static func peers(_ items: [Sighting]) -> String {
        Set(items.map { String($0.peer.prefix(upTo: $0.peer.lastIndex(of: ":") ?? $0.peer.endIndex)) })
            .sorted().joined(separator: ", ")
    }
}

nonisolated enum DirectLoad {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
            newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static func fetch(_ url: String, port: Int) async -> Data? {
        guard let original = URLComponents(string: url), var local = URLComponents(string: "http://[::1]") else {
            return nil
        }
        local.port = port
        local.percentEncodedPath = original.percentEncodedPath
        local.percentEncodedQuery = original.percentEncodedQuery
        guard let target = local.url else { return nil }
        var request = URLRequest(url: target)
        request.setValue(original.encodedHost, forHTTPHeaderField: "Host")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request, delegate: NoRedirect()),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }
}
