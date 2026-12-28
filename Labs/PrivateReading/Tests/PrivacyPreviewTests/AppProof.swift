import Foundation
import MailCore
import PrivateReading
import Testing

@testable import MailApp
@testable import PrivacyLab

private final class Anchor {}

actor Secrets: ImageCacheSecrets {
    private var keys: [String: Data] = [:]

    func load(_ account: String) -> Data? { keys[account] }
    func store(_ secret: Data, for account: String) { keys[account] = secret }
    func forget(_ account: String) { keys.removeValue(forKey: account) }
}

@MainActor
struct AppProof {
    @Test(.timeLimit(.minutes(1))) func privateReadingInDelight() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let evidence = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../.local/private-reading").standardizedFileURL
        let root = evidence.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        let built = Bundle(for: Anchor.self).bundleURL.deletingLastPathComponent().appending(path: "PrivacyLab")
        let services = PreviewServices(executable: built)
        let demo = Walkthrough(root: root, suite: suite, services: services)
        try await services.start()
        do {
            let token = try await demo.firstSession()
            try await demo.reopen(token)
            try demo.report()
        } catch {
            await services.shutdown()
            throw error
        }
        await services.shutdown()
    }
}

@MainActor
private final class Walkthrough {
    private let root: URL
    private let suite: String
    private let services: PreviewServices
    private let relay: HeldRelay
    private let secrets = Secrets()
    private let output = ProcessInfo.processInfo.environment["PRIVACY_APP_REPORT"].map { URL(filePath: $0) }
    private var observations: [Step] = []
    private var connections = [0, 0, 0]
    private let schedule = FetchSchedule(
        delay: .milliseconds(650)...(.milliseconds(650)), spacing: .zero...(.zero), retries: [.milliseconds(300)])

    init(root: URL, suite: String, services: PreviewServices) {
        self.root = root
        self.suite = suite
        self.services = services
        relay = HeldRelay(services.relay)
    }

    private func open(_ mail: PreviewMail) async throws -> (MailSession, Workspace) {
        let images = services.images(schedule: schedule, secrets: secrets)
        let preview = MailPreview(
            accounts: mail.accounts, root: root, defaultsSuite: suite,
            images: PreviewImages(
                relay: relay, schedule: images.schedule, note: images.note, secrets: images.secrets,
                direct: images.direct, openLink: images.openLink))
        let session = MailSession(preview: preview)
        await session.open()
        try #require(session.accounts.isPreview)
        try #require(session.accounts.connected.count == 2)
        let workspace = try #require(session.accounts.connected[.work])
        try #require(session.accounts.current === workspace)
        return (session, workspace)
    }

    private func sync(_ workspace: Workspace) async throws {
        let connection = try #require(workspace.connection)
        workspace.refreshMail()
        await connection.refreshTask?.value
        try #require(connection.problem == nil)
    }

    private func select(_ token: String, in workspace: Workspace) throws -> MailMessage {
        let thread = try #require(workspace.inbox.threads.first { $0.latest.remoteID == "newsletter-" + token })
        workspace.select(thread.id)
        try #require(workspace.inbox.selected?.id == thread.id)
        return thread.latest
    }

    func firstSession() async throws -> String {
        let mail = try PreviewMail(root: root)
        let (session, workspace) = try await open(mail)
        let personal = try #require(session.accounts.connected[.personal])
        let window = PreviewWindow(workspace)
        defer { window.close() }
        try #require(workspace.privacy.mode == .ask)
        let first = try await mail.work.deliver()
        try await sync(workspace)
        let message = try select(first, in: workspace)
        try await window.newsletter(first, photos: 0)
        try #require(await workspace.privacy.notice(for: message)?.outcome == .blocked)
        try await window.shield()
        await workspace.privacy.settle()
        try await check("Ask · deliver, sync and open")
        try #require(services.clickedLink == nil)
        try await window.clickNewsletterLink { services.clickedLink != nil }
        try #require(services.clickedLink?.absoluteString == "https://fieldnotes.example/walks?id=3")
        await workspace.privacy.settle()
        try await check("Link click · cleaned address recorded locally")
        services.clearLink()
        try #require(services.clickedLink == nil)
        try window.pressLoad()
        try await window.newsletter(first, photos: 3)
        try await check("Ask · direct click", direct: first)

        await workspace.chooseImages(.background, includingExisting: false)
        try #require(workspace.privacy.mode == .background)
        try await window.newsletter(first, photos: 0)
        try await check("Private · existing mail excluded")
        let token = try await mail.work.deliver()
        let other = try await mail.personal.deliver()
        session.refresh()
        await workspace.connection?.refreshTask?.value
        await personal.connection?.refreshTask?.value
        await personal.privacy.settle()
        await workspace.privacy.settle()
        try #require(personal.privacy.mode == .ask)
        try #require(personal.receivedThreads.contains { $0.latest.remoteID == "newsletter-" + other })
        try #require(workspace.inbox.selected?.latest.id == message.id)
        try await check("Private · sync before opening, Work only", token: token, shared: true)
        let letter = try select(token, in: workspace)
        let web = try await window.newsletter(token, photos: 3)
        let notice = await workspace.privacy.notice(for: letter)
        try #require(notice?.outcome == .complete)
        try await window.shield()
        if let output { try await window.capture(web, at: output.appending(path: "app-reader.png")) }
        try await check("Private · open with three photos and shield")
        return token
    }

    func reopen(_ token: String) async throws {
        let mail = try PreviewMail(root: root)
        let (session, workspace) = try await open(mail)
        let window = PreviewWindow(workspace)
        defer { window.close() }
        try #require(workspace.privacy.mode == .background)
        let message = try select(token, in: workspace)
        await workspace.privacy.settle()
        try await window.newsletter(token, photos: 3)
        try #require(await workspace.privacy.notice(for: message)?.outcome == .complete)
        try await window.shield()
        try await check("Reopen · cached photos in a new session")
        try await openWhileFetching(mail.work, workspace, window)
        try await deferred(mail.work, workspace)
        try await outage(mail.work, workspace, window)

        await workspace.chooseImages(.never)
        let last = try #require(workspace.inbox.selected?.latest)
        let lastID = try #require(last.remoteID)
        try await window.newsletter(String(lastID.dropFirst("newsletter-".count)), photos: 0)
        try #require(await workspace.privacy.notice(for: last)?.outcome == .off)
        try await window.shield()
        try await mail.work.deliver()
        try await sync(workspace)
        await workspace.privacy.settle()
        try await check("Never · photos removed, next sync silent")
        await workspace.chooseImages(.background)
        let identity = await mail.work.identity
        let folder = identity.directory(under: root.appending(path: "Accounts"))
        let images = folder.appending(path: "images")
        try #require(FileManager.default.fileExists(atPath: images.path))
        try #require(await secrets.load(folder.lastPathComponent) != nil)
        try await session.accounts.disconnect(workspace)
        try #require(!FileManager.default.fileExists(atPath: images.path))
        try #require(await secrets.load(folder.lastPathComponent) == nil)
        try await check("Disconnect · folder and key removed")
    }

    private func openWhileFetching(
        _ mailbox: PreviewMailbox, _ workspace: Workspace, _ window: PreviewWindow
    ) async throws {
        relay.hold()
        defer { relay.release() }
        let early = try await mailbox.deliver()
        try await sync(workspace)
        let held = await relay.held(4)
        let third = "https://" + SyntheticMail.newsletterImages + "/photo/meadow.png?c=" + early
        try #require(held.count == 4)
        try #require(held.compactMap { $0?.key } == [third])
        let current = try select(early, in: workspace)
        let before = try await window.newsletter(early, photos: 2)
        try #require(await workspace.privacy.notice(for: current)?.outcome == .fetching)
        relay.release()
        await workspace.privacy.settle()
        let after = try await window.newsletter(early, photos: 3)
        try #require(before === after)
        try await check("Already open · third photo appeared", token: early)
    }

    private func deferred(_ mailbox: PreviewMailbox, _ workspace: Workspace) async throws {
        for editor in [true, false] {
            if editor { workspace.run(.compose) } else { workspace.showPalette() }
            try #require(editor ? workspace.editor != nil : workspace.palette)
            let token = try await mailbox.deliver()
            try await sync(workspace)
            await workspace.privacy.settle()
            try #require(workspace.connection?.pendingMail != nil)
            try #require(!workspace.inbox.threads.contains { $0.latest.remoteID == "newsletter-" + token })
            try await check(editor ? "Draft · mail deferred" : "Palette · mail deferred", token: token)
            if editor { workspace.run(.fold) } else { workspace.togglePalette() }
            workspace.checkConnection(now: .now)
            try #require(workspace.connection?.pendingMail == nil)
        }
    }

    private func outage(_ mailbox: PreviewMailbox, _ workspace: Workspace, _ window: PreviewWindow) async throws {
        await services.stopRelay()
        connections[0] = 0
        let token = try await mailbox.deliver()
        try await sync(workspace)
        await workspace.privacy.settle()
        let message = try select(token, in: workspace)
        try await window.newsletter(token, photos: 2)
        let notice = await workspace.privacy.notice(for: message)
        try #require(notice?.outcome == .retrying)
        try await window.shield()
        try await check("Relay stopped · retry pending, no direct load")
        try await services.start()
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            try #require(ContinuousClock.now < deadline)
            try await sync(workspace)
            await workspace.privacy.settle()
        } while await workspace.privacy.notice(for: message)?.outcome == .retrying
        try await window.newsletter(token, photos: 3)
        try await check("Relay restarted · later sync recovered", token: token)
    }
}

extension Walkthrough {
    private struct Step: Encodable {
        let name: String
        let traffic: Ledger
    }

    private func check(_ name: String, token: String? = nil, shared: Bool = false, direct: String? = nil) async throws {
        var traffic = try await services.drain()
        let total = traffic.connections
        traffic.connections = zip(total, connections).map(-)
        connections = total
        let expected = token != nil ? [4, 4, shared ? 4 : 1] : [0, 0, direct == nil ? 0 : 3]
        try #require(traffic.counts == expected, "\(name)")
        try #require(traffic.connections == expected, "\(name)")
        let all = traffic.relay + traffic.gateway + traffic.sender
        for secret in ["/pixel?", "/wf/open", "/photo/greeting", "work@example.org", "personal@example.org"] {
            try #require(!all.contains { $0.exposes(secret) }, "\(name) exposed \(secret)")
        }
        if let token { try verify(traffic, token: token, shared: shared) }
        if let direct {
            try #require(traffic.sender.allSatisfy { $0.peer.hasPrefix("[::1]:") && $0.method == "GET" })
            let expected = ["/photo/ridge.png", "/photo/harbor.png", "/photo/meadow.png?c=" + direct]
            try #require(traffic.sender.map(\.target).sorted() == expected.sorted())
        }
        observations.append(Step(name: name, traffic: traffic))
    }

    private func verify(_ traffic: Ledger, token: String, shared: Bool) throws {
        let newsletter = SyntheticMail.newsletterImages
        let receipt = SyntheticMail.receiptImages
        let hidden = [token, newsletter, receipt, "/photo/"]
        try #require(
            traffic.relay.allSatisfy { request in
                request.hasOnlyFixedHeaders && request.body.count == 4_151 && request.decrypted == nil
                    && !hidden.contains(where: request.exposes)
            })
        try #require(Set(traffic.relay.map(\.body)) == Set(traffic.gateway.map(\.body)))
        try #require(
            traffic.gateway.allSatisfy { item in
                item.peer.hasPrefix("127.0.0.1:") && !item.headers.values.contains { $0.contains("::1") }
                    && item.decrypted?.headers.values.contains { $0.contains("::1") } == false
            })
        try #require(
            traffic.sender.allSatisfy { item in
                item.peer.hasPrefix("127.0.0.1:") && item.headers["user-agent"] == "ImageGateway/1.0"
            })
        let opened = traffic.gateway.compactMap(\.decrypted)
        let urls = opened.filter { $0.outcome == "fetched" }.map { $0.authority + $0.path }
        let common = [newsletter + "/photo/ridge.png", newsletter + "/photo/harbor.png", receipt + "/photo/van.png"]
        let expected = (shared ? common : []) + [newsletter + "/photo/meadow.png?c=" + token]
        try #require(urls.sorted() == expected.sorted())
        try #require(opened.count { $0.outcome == "cover" } == 4 - expected.count)
        let requests = traffic.sender.map { ($0.headers["host"] ?? "") + $0.target }
        try #require(requests.sorted() == expected.sorted())
    }

    func report() throws {
        guard let output else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(observations).write(to: output.appending(path: "app-report.json"), options: .atomic)
        let lines = observations.map { step in
            step.traffic.counts.map(String.init).joined(separator: "   ") + "   " + step.name
        }
        LabCommand.write(
            """

            Delight · synthetic mail in an offscreen window
            Requests at relay, gateway and sender
            \(lines.joined(separator: "\n"))
            All private posts carried 4,151 sealed bytes. No tracker or recipient address left the app.
            Evidence in \(output.path)/app-report.json and app-reader.png

            """)
    }
}
