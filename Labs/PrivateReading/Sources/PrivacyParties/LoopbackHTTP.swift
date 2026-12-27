import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import PrivateReading

private let headerLimits: NIOHTTPDecoderLimitConfiguration = {
    var limits = NIOHTTPDecoderLimitConfiguration()
    limits.maxHeaderFieldSize = 8_192
    limits.maxHeaderListSize = 16_384
    limits.maxHeaderFieldCount = 64
    return limits
}()

struct Reply: Sendable {
    let status: Int
    var type: String?
    var body = Data()
    var location: String?
    var deadline: ContinuousClock.Instant?
    var decrypted: Sighting.Decrypted?
}

struct Request: Sendable {
    static let limit = Envelope.paddedRequestBytes + 128
    var head: HTTPRequestHead
    let arrival = ContinuousClock.now
    let date = Date.now
    var body = Data()

    func rejection(at path: String) -> Reply? {
        guard head.uri == path else { return Reply(status: 404) }
        guard head.method == .POST else { return Reply(status: 405) }
        guard head.headers["content-type"].map({ $0.lowercased() }) == [Envelope.requestType] else {
            return Reply(status: 415)
        }
        return nil
    }
}

private typealias Connection = NIOAsyncChannel<HTTPServerRequestPart, Never>
private typealias Listener = NIOAsyncChannel<Connection, Never>

struct LoopbackServer: Sendable {
    let port: Int
    let address: String
    private let task: Task<Void, Never>

    static func start(
        _ party: Party, address: String, connected: (@Sendable () async -> Void)? = nil,
        observe: @escaping @Sendable (Sighting) async -> Void,
        respond: @escaping @Sendable (Request) async throws -> Reply
    ) async throws -> Self {
        let socket = try SocketAddress(ipAddress: address, port: 0)
        let listener = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .serverChannelOption(.backlog, value: 32)
            .bind(to: socket, serverBackPressureStrategy: .init(lowWatermark: 1, highWatermark: 4)) { channel in
                channel.eventLoop.makeCompletedFuture {
                    let timeout = channel.eventLoop.scheduleTask(in: .seconds(30)) { channel.close(promise: nil) }
                    channel.closeFuture.whenComplete { _ in timeout.cancel() }
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline(
                        withPipeliningAssistance: false, withEncoderConfiguration: .init(),
                        withDecoderLimitConfiguration: headerLimits)
                    return try Connection(wrappingChannelSynchronously: channel)
                }
            }
        guard let port = listener.channel.localAddress?.port, let bound = listener.channel.localAddress?.ipAddress
        else {
            listener.channel.close(promise: nil)
            throw URLError(.cannotConnectToHost)
        }
        let handler = Handler(party: party, port: port, connected: connected, observe: observe, respond: respond)
        return Self(port: port, address: bound, task: Task { await handler.accept(listener) })
    }

    func stop() async {
        task.cancel()
        await task.value
    }
}

private struct Handler: Sendable {
    let party: Party
    let port: Int
    let connected: (@Sendable () async -> Void)?
    let observe: @Sendable (Sighting) async -> Void
    let respond: @Sendable (Request) async throws -> Reply

    func accept(_ listener: Listener) async {
        do {
            try await listener.executeThenClose { incoming in
                try await withThrowingTaskGroup(of: Void.self) { group in
                    var count = 0
                    defer { group.cancelAll() }
                    for try await connection in incoming {
                        await connected?()
                        group.addTask { await serve(connection) }
                        count += 1
                        if count == 32 {
                            try await group.next()
                            count -= 1
                        }
                    }
                }
            }
        } catch {
            listener.channel.close(promise: nil)
        }
    }

    private func serve(_ connection: Connection) async {
        let channel = connection.channel
        let session = Task {
            try await connection.executeThenClose { inbound in
                var current: Request?
                for try await part in inbound {
                    switch part {
                    case .head(let head): current = Request(head: head)
                    case .body(let bytes):
                        guard let size = current?.body.count else { return }
                        guard bytes.readableBytes <= Request.limit - size else {
                            if let current { try await send(Reply(status: 413), for: current, on: channel) }
                            return
                        }
                        current?.body.append(contentsOf: bytes.readableBytesView)
                    case .end(let trailers):
                        guard var request = current else { return }
                        if let trailers { request.head.headers.add(contentsOf: trailers) }
                        let reply: Reply
                        do {
                            reply = try await respond(request)
                        } catch {
                            reply = Reply(status: 500)
                        }
                        try await send(reply, for: request, on: channel)
                        return
                    }
                }
            }
        }
        channel.closeFuture.whenComplete { _ in session.cancel() }
        await withTaskCancellationHandler {
            _ = await session.result
        } onCancel: {
            session.cancel()
            channel.close(promise: nil)
        }
    }

    private func send(_ reply: Reply, for request: Request, on channel: Channel) async throws {
        let remote = channel.remoteAddress
        let address = remote?.ipAddress ?? ""
        let host = address.contains(":") ? "[\(address)]" : address
        let headers = Dictionary(
            request.head.headers.map { ($0.name.lowercased(), $0.value) }, uniquingKeysWith: { "\($0), \($1)" })
        await observe(
            Sighting(
                party: party, date: request.date, listener: port, peer: "\(host):\(remote?.port ?? 0)",
                method: request.head.method.rawValue, target: request.head.uri, headers: headers, body: request.body,
                responseStatus: reply.status, responseBytes: reply.body.count, decrypted: reply.decrypted))
        if let deadline = reply.deadline { try await Task.sleep(until: deadline, clock: .continuous) }
        var head = HTTPResponseHead(version: request.head.version, status: .init(statusCode: reply.status))
        head.headers.add(name: "Content-Length", value: String(reply.body.count))
        head.headers.add(name: "Cache-Control", value: "no-store")
        if let type = reply.type { head.headers.add(name: "Content-Type", value: type) }
        if let location = reply.location { head.headers.add(name: "Location", value: location) }
        head.headers.add(name: "Connection", value: "close")
        channel.write(HTTPServerResponsePart.head(head), promise: nil)
        if !reply.body.isEmpty {
            channel.write(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: reply.body))), promise: nil)
        }
        try await channel.writeAndFlush(HTTPServerResponsePart.end(nil)).get()
    }
}

enum LoopbackClient {
    static func send(
        to port: Int, head: HTTPRequestHead, body: Data = Data(), limit: Int, timeout: TimeAmount
    ) async throws -> Reply {
        guard (1...65_535).contains(port) else { throw URLError(.badURL) }
        let address = try SocketAddress(ipAddress: "127.0.0.1", port: port)
        let deadline = NIODeadline.now() + timeout
        let connection = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton).connectTimeout(timeout)
            .connect(to: address) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHTTPClientHandlers(decoderLimitConfiguration: headerLimits)
                    return try NIOAsyncChannel<HTTPClientResponsePart, HTTPClientRequestPart>(
                        wrappingChannelSynchronously: channel)
                }
            }
        let channel = connection.channel
        let timer = channel.eventLoop.scheduleTask(deadline: deadline) { channel.close(promise: nil) }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await connection.executeThenClose { inbound, outbound in
                try await outbound.write(.head(head))
                if !body.isEmpty { try await outbound.write(.body(.byteBuffer(ByteBuffer(bytes: body)))) }
                try await outbound.write(.end(nil))
                var response: HTTPResponseHead?
                var bytes = Data()
                for try await part in inbound {
                    switch part {
                    case .head(let head):
                        response = head
                        if let size = head.headers.first(name: "content-length").flatMap(Int.init), size > limit {
                            throw URLError(.dataLengthExceedsMaximum)
                        }
                    case .body(let chunk):
                        guard chunk.readableBytes <= limit - bytes.count else {
                            throw URLError(.dataLengthExceedsMaximum)
                        }
                        bytes.append(contentsOf: chunk.readableBytesView)
                    case .end:
                        guard let response else { throw URLError(.badServerResponse) }
                        return Reply(
                            status: Int(response.status.code), type: response.headers.first(name: "content-type"),
                            body: bytes)
                    }
                }
                throw URLError(.networkConnectionLost)
            }
        } onCancel: {
            channel.close(promise: nil)
        }
    }
}
