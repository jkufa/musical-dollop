import Foundation
import NIOHTTP1
import PrivateReading
import Synchronization

public struct Gateway: Sendable {
    let server: LoopbackServer
    public let key: GatewayKey
    public var port: Int { server.port }

    public static func start(
        origins: [String: Int], clock: @escaping @Sendable () -> Date = { .now },
        interval: Duration = .milliseconds(250), replayCapacity: Int = 4_096,
        connected: (@Sendable () async -> Void)? = nil,
        observe: @escaping @Sendable (Sighting) async -> Void
    ) async throws -> Self {
        let identity = GatewayIdentity()
        let window = Mutex(ReplayWindow(capacity: replayCapacity))
        let server = try await LoopbackServer.start(
            .gateway, address: "127.0.0.1", connected: connected, observe: observe
        ) { request in
            if let rejection = request.rejection(at: "/gateway") { return rejection }
            guard let opened = try? identity.open(request.body) else { return Reply(status: 422) }
            let result: Outcome? =
                opened.isWellFormed
                ? window.withLock { $0.claim(opened, now: clock()) } : Outcome(status: 400, label: "malformed")
            let outcome: Outcome
            if let result {
                outcome = result
            } else {
                outcome = await fetch(opened, origins: origins)
            }
            let body = try opened.seal(status: outcome.status, body: outcome.body)
            var deadline: ContinuousClock.Instant?
            if interval > .zero {
                let elapsed = request.arrival.duration(to: .now)
                let next = Int(elapsed / interval) + 1
                deadline = request.arrival.advanced(by: interval * next)
            }
            return Reply(
                status: 200, type: Envelope.responseType, body: body, deadline: deadline,
                decrypted: .init(
                    authority: opened.authority, path: opened.path, headers: opened.headers, outcome: outcome.label))
        }
        return Self(server: server, key: identity.key)
    }

    public func stop() async { await server.stop() }

    private static func fetch(_ request: OpenedRequest, origins: [String: Int]) async -> Outcome {
        guard request.method == "GET" else { return Outcome(status: 405, label: "refused") }
        if request.authority == Cover.authority && request.path == Cover.path {
            return Outcome(status: 204, label: "cover")
        }
        guard let port = origins[request.authority], request.authority == request.authority.lowercased(),
            request.path.hasPrefix("/"), !request.path.hasPrefix("//"),
            !request.path.contains("\\"), !request.path.contains("#"),
            request.path.utf8.allSatisfy({ (33...126).contains($0) })
        else { return Outcome(status: 403, label: "refused") }

        let headers = HTTPHeaders([
            ("Host", request.authority), ("Accept", "image/*"),
            ("User-Agent", "ImageGateway/1.0"), ("Accept-Language", "en"),
        ])
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: request.path, headers: headers)
        do {
            let reply = try await LoopbackClient.send(to: port, head: head, limit: 4_000_000, timeout: .seconds(8))
            guard reply.status == 200, !reply.body.isEmpty else { return .failed }
            return Outcome(status: 200, label: "fetched", body: reply.body)
        } catch {
            return .failed
        }
    }
}

private struct Outcome: Sendable {
    let status: Int
    let label: String
    var body = Data()
    static let failed = Outcome(status: 502, label: "failed")
}

private struct ReplayWindow {
    private let capacity: Int
    private var expires: [Data: Date] = [:]

    init(capacity: Int) { self.capacity = capacity }

    mutating func claim(_ request: OpenedRequest, now: Date) -> Outcome? {
        if let expiry = expires[request.encapsulatedKey], expiry >= now {
            return Outcome(status: 400, label: "replayed")
        }
        guard let date = request.date, abs(date.timeIntervalSince(now)) <= 300 else {
            return Outcome(status: 400, label: "stale")
        }
        if expires.count >= capacity { expires = expires.filter { $0.value >= now } }
        guard expires.count < capacity else { return Outcome(status: 503, label: "full") }
        expires[request.encapsulatedKey] = date.addingTimeInterval(300)
        return nil
    }
}
