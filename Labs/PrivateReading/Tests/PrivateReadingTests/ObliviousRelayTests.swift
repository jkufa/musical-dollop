import CoreGraphics
import Foundation
import ImageIO
@_spi(Pacing) import MailCore
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import PrivateReading

private final class Gateway: Sendable {
    let identity = GatewayIdentity()
    let status = Mutex(200)
    let requests = Mutex<[String]>([])
    let sizes = Mutex<[Int]>([])
    let image: Data

    init(image: Data) {
        self.image = image
    }

    func exchange(_ body: Data) throws -> Data {
        sizes.withLock { $0.append(body.count) }
        let request = try identity.open(body)
        requests.withLock { $0.append("https://\(request.authority)\(request.path)") }
        guard request.authority != Cover.authority else { return try request.seal(status: 204) }
        return try request.seal(status: status.withLock { $0 }, body: image)
    }

    var count: Int { sizes.withLock(\.count) }

    var fetched: [String] { requests.withLock { $0.filter { !$0.contains(Cover.authority) } } }
}

struct ObliviousRelayTests {
    private static let hero = "https://images.example/hero.png"

    private func picture() throws -> Data {
        let bitmap = try #require(
            CGContext(
                data: nil, width: 24, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(bitmap.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private func html(_ sources: String...) throws -> ReaderHTML {
        try #require(ReaderHTML.prepare(sources.map { "<img src=\"\($0)\" alt=\"Photo\">" }.joined()))
    }

    private func images(_ gateway: Gateway) -> PrivateImages {
        PrivateImages(
            recipients: ["reader@example.org"],
            relay: ObliviousRelay(key: gateway.identity.key, transport: { try gateway.exchange($0) }),
            pacing: .timed { _, _ in await Task.yield() })
    }

    @Test func coversAndImagesTravelAtOneSize() async throws {
        let gateway = Gateway(image: try picture())
        let mail = try html(Self.hero)
        let account = images(gateway)
        await account.receive(mail)
        await account.settle()
        #expect(gateway.fetched == [Self.hero])
        #expect(gateway.count == 4)
        #expect(gateway.sizes.withLock { Set($0).count } == 1)
        #expect(await account.open(mail.images, inline: [:]).count == 1)
    }

    enum Failure: CaseIterable, Sendable { case badGateway, unavailable, notFound, connection, lostReply }

    @Test(arguments: Failure.allCases)
    func aFailedRequestIsNeverRepeated(_ failure: Failure) async throws {
        let gateway = Gateway(image: try picture())
        let broken = Mutex(true)
        let start = Date.now
        let clock = Mutex(start)
        let relay = ObliviousRelay(key: gateway.identity.key) { body in
            guard broken.withLock(\.self) else { return try gateway.exchange(body) }
            if failure == .connection { throw URLError(.cannotConnectToHost) }
            let reply = try gateway.exchange(body)
            if failure == .lostReply { throw URLError(.networkConnectionLost) }
            return reply
        }
        let account = PrivateImages(
            recipients: ["reader@example.org"], relay: relay, schedule: FetchSchedule(retries: [.seconds(10)]),
            now: { clock.withLock(\.self) }, pacing: .timed { _, _ in await Task.yield() })
        let raw = """
            From: Photos <photos@example.org>
            To: reader@example.org
            Subject: A photo
            Content-Type: text/html; charset=utf-8

            <img src="\(Self.hero)" alt="Photo">
            """
        let mail = RemoteMessage(id: "photo", raw: Data(raw.utf8), unread: true, date: start)
        let threads = WireMail.threads([mail], account: "reader@example.org")
        let message = try #require(threads.first?.latest)
        let statuses: [Failure: Int] = [.badGateway: 502, .unavailable: 503, .notFound: 404]
        gateway.status.withLock { $0 = statuses[failure] ?? 200 }
        await account.sync(threads)
        await account.settle()
        let sent = gateway.count
        #expect(await account.report(for: message)?.progress == .finished)
        gateway.status.withLock { $0 = 200 }
        broken.withLock { $0 = false }
        for seconds in [10.0, 60, 86_400] {
            clock.withLock { $0 = start.addingTimeInterval(seconds) }
            await account.sync(threads)
            await account.settle()
        }
        #expect(gateway.count == sent)
        #expect(await account.open([Self.hero], inline: [:]).isEmpty)
    }

    @Test func oversizedAddressesNeverShrinkARound() async throws {
        let gateway = Gateway(image: try picture())
        let long = "https://images.example/" + String(repeating: "x", count: 5_000) + ".png"
        let mail = try html(long, Self.hero)
        let account = images(gateway)
        await account.receive(mail)
        await account.settle()
        #expect(gateway.fetched == [Self.hero])
        #expect(gateway.count == 4)
        #expect(await account.summary(for: mail).unavailable == 1)
        await account.receive(try html(long))
        await account.settle()
        #expect(gateway.count == 4)
    }

    @Test func addressesNearTheSizeLimitStillFillTheRound() async throws {
        let gateway = Gateway(image: try picture())
        for length in 4_005..<4_020 {
            let account = images(gateway)
            let before = gateway.count
            let long = "https://images.example/" + String(repeating: "a", count: length)
            await account.receive(try html(long, Self.hero))
            await account.settle()
            #expect(gateway.count == before + 4)
        }
        #expect(gateway.sizes.withLock { Set($0) }.count == 1)
    }
}
