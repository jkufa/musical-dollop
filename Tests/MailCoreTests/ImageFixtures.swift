import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import MailCore

final class FakeRelay: ImageRelay {
    let online = Mutex(true)
    let refuses = Mutex(false)
    let failing = Mutex<Set<String>>([])
    let failure = Mutex<any Error>(ImageRelayError.unsent)
    let requests = Mutex<[String?]>([])
    let image: Data
    let limit: Int
    private let gate: @Sendable () async -> Void

    init(image: Data, limit: Int = 4_000, gate: @escaping @Sendable () async -> Void = { await Task.yield() }) {
        self.image = image
        self.limit = limit
        self.gate = gate
    }

    func carries(_ image: RemoteImage) -> Bool { image.path.utf8.count <= limit }

    func request(_ image: RemoteImage?, at _: Date) async throws -> RelayReply {
        await gate()
        requests.withLock { $0.append(image?.key) }
        let fails = image.map { image in failing.withLock { $0.contains(image.key) } } ?? false
        guard !fails, online.withLock({ $0 }) else { throw failure.withLock { $0 } }
        return image == nil || refuses.withLock({ $0 }) ? .refused : .image(self.image)
    }

    var count: Int { requests.withLock(\.count) }

    var isIdle: Bool { requests.withLock(\.isEmpty) }

    var fetched: [String] { requests.withLock { $0.compactMap(\.self) } }
}

final class StallingRelay: ImageRelay {
    private let first: Mutex<Bool>
    private let stalled = Mutex(false)
    private let proceeds = Mutex(false)
    private let count = Mutex(0)

    init(stalls: Bool = true) { first = Mutex(stalls) }

    var isStalled: Bool { stalled.withLock { $0 } }
    var requests: Int { count.withLock { $0 } }

    func proceed() { proceeds.withLock { $0 = true } }

    func carries(_: RemoteImage) -> Bool {
        let stalls = first.withLock { first in
            defer { first = false }
            return first
        }
        guard stalls else { return true }
        stalled.withLock { $0 = true }
        let deadline = ContinuousClock.now + .seconds(5)
        while !proceeds.withLock({ $0 }), ContinuousClock.now < deadline { usleep(1_000) }
        return true
    }

    func request(_: RemoteImage?, at _: Date) -> RelayReply {
        count.withLock { $0 += 1 }
        return .refused
    }
}

final class FakeClock: Sendable {
    private let time: Mutex<Date>

    init(_ start: Date) { time = Mutex(start) }

    var now: Date { time.withLock { $0 } }

    func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
}

final class FakeSecrets: ImageCacheSecrets {
    let saved = Mutex<[String: Data]>([:])
    let locked = Mutex(false)

    func load(_ account: String) throws -> Data? {
        try unlock()
        return saved.withLock { $0[account] }
    }

    func store(_ secret: Data, for account: String) throws {
        try unlock()
        saved.withLock { $0[account] = secret }
    }

    func forget(_ account: String) throws {
        try unlock()
        saved.withLock { $0[account] = nil }
    }

    private func unlock() throws {
        if locked.withLock({ $0 }) { throw ImageStorageError.locked }
    }
}

final class SlowSecrets: ImageCacheSecrets {
    let started = AsyncStream<Void>.makeStream()
    let gate = AsyncStream<Void>.makeStream()
    private let secrets: FakeSecrets

    init(_ secrets: FakeSecrets) { self.secrets = secrets }

    func load(_ account: String) async throws -> Data? {
        started.continuation.yield()
        for await _ in gate.stream { break }
        return try secrets.load(account)
    }

    func store(_ secret: Data, for account: String) throws { try secrets.store(secret, for: account) }

    func forget(_ account: String) throws { try secrets.forget(account) }
}

enum ImageFixture {
    static func picture(width: Int = 24, height: Int = 16) throws -> Data {
        let bitmap = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(bitmap.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    static func markup(_ sources: [String]) -> String {
        "<p>News</p>" + sources.map { "<img src=\"\($0)\" alt=\"Photo\">" }.joined()
    }

    static func html(_ sources: String...) throws -> ReaderHTML { try html(sources) }

    static func html(_ sources: [String]) throws -> ReaderHTML { try #require(ReaderHTML.prepare(markup(sources))) }

    static func message(
        _ id: Int, _ sources: [String], deliveredTo: String? = nil, date: Date? = nil
    ) -> MailMessage {
        MailMessage(
            id: id, sender: "News", address: "news@example.com", timestamp: "Today", body: .html(markup(sources)),
            deliveredTo: deliveredTo, remoteID: "remote-\(id)", order: MailOrder(date: date, position: id))
    }

    static func thread(_ messages: MailMessage...) throws -> MailThread {
        let latest = try #require(messages.last)
        return MailThread(
            id: latest.id, subject: "News", preview: "News", unread: true, earlier: messages.dropLast(), latest: latest)
    }
}
