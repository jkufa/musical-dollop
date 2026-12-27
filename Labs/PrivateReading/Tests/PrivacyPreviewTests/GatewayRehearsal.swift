import Foundation
import ImageIO
import MailCore
import Testing

@testable import MailApp
@testable import PrivacyLab
@testable import PrivateReading

private enum Stage {
    static let relayFile = ProcessInfo.processInfo.environment["DELIGHT_GATEWAY_RELAY"]
    static let evidence = ProcessInfo.processInfo.environment["DELIGHT_GATEWAY_EVIDENCE"]
}

private enum LengthEncodingEdge {
    static let oneOrTwoBytes = [62, 63, 64]
    static let twoOrFourBytes = [16_382, 16_383, 16_384]
}

@Suite(.serialized, .enabled(if: Stage.relayFile != nil, "Runs inside scripts/image-gateway.sh rehearse."))
struct GatewayRehearsal {
    private let configuration: RelayConfiguration

    init() throws {
        configuration = try RelayConfiguration(file: URL(filePath: #require(Stage.relayFile)))
    }

    @MainActor
    @Test(.timeLimit(.minutes(1))) func newMailShowsItsPhotos() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: "gateway-rehearsal-" + suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let services = PreviewServices(executable: URL(filePath: "/no-local-process"), configuration: configuration)
        defer {
            defaults.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        }
        try await services.start()
        do {
            try await showPhotos(root: root, suite: suite, services: services)
        } catch {
            await services.shutdown()
            throw error
        }
        #expect(await services.relay.problem == nil)
        await services.shutdown()
    }

    @MainActor
    private func showPhotos(root: URL, suite: String, services: PreviewServices) async throws {
        let mail = try PreviewMail(root: root)
        let schedule = FetchSchedule(
            delay: .milliseconds(50)...(.milliseconds(50)), spacing: .zero...(.zero), retries: [.milliseconds(300)])
        let session = MailSession(
            preview: MailPreview(
                accounts: mail.accounts, root: root, defaultsSuite: suite,
                images: services.images(schedule: schedule, secrets: Secrets())))
        await session.open()
        let workspace = try #require(session.accounts.connected[.work])
        let window = PreviewWindow(workspace)
        defer { window.close() }
        await workspace.chooseImages(.background, includingExisting: false)
        let token = try await mail.work.deliver()
        workspace.refreshMail()
        await workspace.connection?.refreshTask?.value
        await workspace.privacy.settle()
        let thread = try #require(workspace.inbox.threads.first { $0.latest.remoteID == "newsletter-" + token })
        workspace.select(thread.id)
        let web = try await window.newsletter(token, photos: 3)
        #expect(await workspace.privacy.notice(for: thread.latest)?.outcome == .complete)
        try await window.shield()
        if let evidence = Stage.evidence {
            try await window.capture(web, at: URL(filePath: evidence).appending(path: "app-reader.png"))
        }
    }

    @Test(
        .timeLimit(.minutes(1)), arguments: zip(["small", "medium", "large", "huge"], Envelope.sealedResponseLengths))
    @concurrent func everyReplySizeOpens(name: String, length: Int) async throws {
        let sealed = try seal("/size/\(name).png")
        let reply = try await RelayClient(relay: configuration.url).send(sealed.body)
        #expect(reply.count == length)
        let opened = try sealed.open(reply)
        #expect(opened.status == 200)
        #expect(opened.body.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test(
        .timeLimit(.minutes(1)), arguments: LengthEncodingEdge.oneOrTwoBytes,
        LengthEncodingEdge.oneOrTwoBytes + LengthEncodingEdge.twoOrFourBytes)
    @concurrent func hostsPathsAndImagesOpenAtEveryLengthEncodingEdge(name: Int, image: Int) async throws {
        func filled(_ start: String, _ end: String) -> String {
            start + String(repeating: "a", count: name - start.utf8.count - end.utf8.count) + end
        }
        let sealed = try seal(filled("/edge/\(image)/", ".gif"), at: filled("images.", ".example"))
        let reply = try await RelayClient(relay: configuration.url).send(sealed.body)
        #expect(reply.count == Envelope.sealedResponseLengths[0])
        let opened = try sealed.open(reply)
        #expect(opened.status == 200)
        #expect(opened.body.count == image)
        let source = try #require(CGImageSourceCreateWithData(opened.body as CFData, nil))
        #expect(CGImageSourceGetStatus(source) == .statusComplete)
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil) != nil)
    }

    @Test(.timeLimit(.minutes(1))) @concurrent func thePreviewCarriesTheLargestImage() async throws {
        let relay = PreviewRelay()
        await relay.connect(url: configuration.url, key: configuration.key)
        let image = try #require(RemoteImage("https://images.fieldnotes.example/size/huge.png"))
        guard case .image(let data) = try await relay.request(image, at: .now) else {
            Issue.record("The gateway refused the largest image.")
            return
        }
        #expect(data.count > 3_900_000)
    }

    @Test @concurrent func refusalsAndCoversOpenAlike() async throws {
        let client = RelayClient(relay: configuration.url)
        let repeated = try seal("/photo/ridge.png")
        _ = try await client.send(repeated.body)
        let requests = try [
            (seal(Cover.path, at: Cover.authority), 204), (seal("/photo/unlisted.png"), 403),
            (seal("/photo/ridge.png", at: "images.stranger.example"), 403), (repeated, 400),
            (seal("/photo/ridge.png", date: .now - 3_600), 400),
        ]
        for (request, status) in requests {
            let reply = try await client.send(request.body)
            #expect(reply.count == Envelope.sealedResponseLengths[0])
            #expect(try request.open(reply).status == status)
        }
    }

    private func seal(
        _ path: String, at authority: String = "images.fieldnotes.example", date: Date = .now
    ) throws -> SealedRequest {
        try SealedRequest(path: path, authority: authority, date: date, key: configuration.key)
    }
}
