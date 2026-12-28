import Foundation
import ImageIO
import NIOHTTP1
import NIOPosix
import PrivateReading
import Synchronization
import Testing

@testable import PrivacyParties

private let authority = "images.fieldnotes.example"
private let date = Date(timeIntervalSince1970: 1_800_000_000)
private let clientHeaders = [
    "Cookie": "session=synthetic", "X-Forwarded-For": "::1", "Forwarded": "for=\"[::1]\"",
    "Via": "1.1 synthetic", "User-Agent": "TestReader", "Accept-Language": "fr",
]

extension Data {
    fileprivate func replacing(_ range: Range<Index>, with text: String) -> Data {
        self[..<range.lowerBound] + Data(text.utf8) + self[range.upperBound...]
    }
}

private actor Records {
    private var events: [Sighting] = []

    func append(_ event: Sighting) { events.append(event) }
    func at(_ party: Party) -> [Sighting] { events.filter { $0.party == party } }
}

private struct Lab: Sendable {
    let sender: SenderOrigin
    let gateway: Gateway
    let relay: Relay
    let records: Records
    let session: URLSession

    func seal(_ path: String, host: String = authority, at time: Date = date) throws -> SealedRequest {
        try SealedRequest(path: path, authority: host, date: time, key: gateway.key)
    }

    func send(
        _ body: Data, route: String = "/relay", type: String = Envelope.requestType, method: String = "POST"
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(URL(string: "http://[::1]:\(relay.port)\(route)"))
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.allHTTPHeaderFields = clientHeaders
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        return (data, try #require(response as? HTTPURLResponse))
    }

    func open(_ request: SealedRequest) async throws -> (status: Int, body: Data) {
        let (data, response) = try await send(request.body)
        #expect(response.statusCode == 200)
        #expect(response.mimeType == Envelope.responseType)
        #expect(response.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        #expect(response.value(forHTTPHeaderField: "Connection") == "close")
        #expect(data.count == Envelope.sealedResponseLengths.first)
        return try request.open(data)
    }

    func stop() async {
        session.invalidateAndCancel()
        await relay.stop()
        await gateway.stop()
        await sender.stop()
    }
}

private func withLab(
    capacity: Int = 64, clock: @escaping @Sendable () -> Date = { date },
    _ test: (Lab) async throws -> Void
) async throws {
    let records = Records()
    let sender = try await SenderOrigin.start(observe: { await records.append($0) })
    let gateway = try await Gateway.start(
        origins: [authority: sender.ports[0]], clock: clock, interval: .milliseconds(5), replayCapacity: capacity,
        observe: { await records.append($0) })
    let relay = try await Relay.start(gatewayPort: gateway.port, observe: { await records.append($0) })
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 3
    let lab = Lab(
        sender: sender, gateway: gateway, relay: relay, records: records,
        session: URLSession(configuration: configuration))
    do {
        try await test(lab)
    } catch {
        await lab.stop()
        throw error
    }
    await lab.stop()
}

private func checkPNG(_ bytes: Data, width: Int, height: Int) throws {
    #expect(bytes.count < 65_000)
    let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == width)
    #expect(image.height == height)
}

struct PartiesTests {
    @Test func sequentialLoadsInOneSessionUseDistinctRelayConnections() async throws {
        try await withLab { lab async throws in
            #expect(try await lab.open(lab.seal("/pixel/first")).status == 200)
            #expect(try await lab.open(lab.seal("/pixel/second")).status == 200)
            let peers = await lab.records.at(.relay).map(\.peer)
            #expect(peers.count == 2)
            #expect(peers.allSatisfy { $0.hasPrefix("[::1]:") })
            #expect(Set(peers).count == 2)
            #expect(await lab.records.at(.sender).map(\.target) == ["/pixel/first", "/pixel/second"])
        }
    }

    @Test func throwingResponderRecordsAnEmptyServerError() async throws {
        let records = Records()
        let server = try await LoopbackServer.start(
            .sender, address: "127.0.0.1", observe: { await records.append($0) },
            respond: { _ in throw CocoaError(.fileReadUnknown) })
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/failure", headers: ["Host": authority])
        let result: Reply
        do {
            result = try await LoopbackClient.send(to: server.port, head: head, limit: 1_024, timeout: .seconds(10))
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
        #expect(result.status == 500)
        #expect(result.body.isEmpty)
        let sightings = await records.at(.sender)
        #expect(sightings.map(\.target) == ["/failure"])
        #expect(sightings.map(\.responseStatus) == [500])
        #expect(sightings.map(\.responseBytes) == [0])
    }

    @Test func stripsIdentifyingHeadersAndPreservesSealedBytes() async throws {
        try await withLab { lab async throws in
            let path = "/photo/mountains?edition=two"
            let request = try lab.seal(path)
            let result = try await lab.open(request)
            #expect(result.status == 200)
            try checkPNG(result.body, width: 960, height: 480)

            let relay = try #require(await lab.records.at(.relay).first)
            #expect(relay.peer.hasPrefix("[::1]:"))
            #expect(relay.body == request.body)
            #expect(relay.decrypted == nil)
            #expect(relay.headers["cookie"] == clientHeaders["Cookie"])
            #expect(relay.body.range(of: Data(path.utf8)) == nil)

            let gateway = try #require(await lab.records.at(.gateway).first)
            #expect(gateway.peer.hasPrefix("127.0.0.1:"))
            #expect(gateway.body == request.body)
            #expect(gateway.headers.keys.sorted() == ["content-length", "content-type", "host"])
            #expect(gateway.decrypted?.path == path)
            #expect(gateway.decrypted?.headers.keys.sorted() == ["date", "host"])
            #expect(gateway.decrypted?.outcome == "fetched")

            let sender = try #require(await lab.records.at(.sender).first)
            #expect(sender.listener == lab.sender.ports[0])
            #expect(sender.peer.hasPrefix("127.0.0.1:"))
            #expect(sender.target == path)
            #expect(
                sender.headers == [
                    "host": authority, "accept": "image/*", "user-agent": "ImageGateway/1.0", "accept-language": "en",
                ])
        }
    }

    @Test func bindsOnlyToLoopbackAndSeparatesDirectTraffic() async throws {
        try await withLab { lab async throws in
            #expect(lab.sender.servers.map(\.address) == ["127.0.0.1", "::1"])
            #expect(lab.relay.server.address == "::1")
            #expect(lab.gateway.server.address == "127.0.0.1")
            let port = lab.sender.ports[1]
            let url = try #require(URL(string: "http://[::1]:\(port)/pixel.gif?reader=example"))
            let (bytes, _) = try await lab.session.data(from: url)
            try checkPNG(bytes, width: 1, height: 1)
            let direct = try #require(await lab.records.at(.sender).first)
            #expect(direct.listener == port)
            #expect(direct.peer.hasPrefix("[::1]:"))
            #expect(direct.target == "/pixel.gif?reader=example")
            #expect(await lab.records.at(.relay).isEmpty)
        }
    }

    @Test func refusesUnmappedHostsInvalidPathsAndStaleDates() async throws {
        try await withLab { lab async throws in
            for host in ["other.example", authority.uppercased(), authority + ":443", "reader@" + authority] {
                #expect(try await lab.open(lab.seal("/photo/one", host: host)).status == 403)
            }
            for path in [
                "http://other.example/", "//other.example", "/bad path", "/a\r\nHost:other", "/\\other", "/#fragment",
            ] {
                #expect(try await lab.open(lab.seal(path)).status == 403)
            }
            for offset: TimeInterval in [-360, 360] {
                #expect(try await lab.open(lab.seal("/photo/one", at: date.addingTimeInterval(offset))).status == 400)
            }
            #expect(await lab.records.at(.sender).isEmpty)
        }
    }

    @Test func unknownAndUndecryptableKeysAreBareErrors() async throws {
        try await withLab { lab async throws in
            for identifier: UInt8 in [1, 99] {
                let key = GatewayIdentity(identifier: identifier).key
                let request = try SealedRequest(path: "/pixel", authority: authority, date: date, key: key)
                let (data, response) = try await lab.send(request.body)
                #expect(data.isEmpty)
                #expect(response.statusCode == 422)
            }
            #expect(try await lab.send(Data([1, 2, 3])).1.statusCode == 422)
            #expect(await lab.records.at(.sender).isEmpty)
        }
    }

    @Test func malformedInnerRequestsGetASealedRefusalAndNoFetch() async throws {
        try await withLab { lab async throws in
            let message = try SealedRequest.message(
                path: "/photo/a", authority: authority, date: "Fri, 15 Jan 2027 08:00:00 GMT")
            let scheme = try #require(message.range(of: Data("https".utf8)))
            let host = try #require(message.range(of: Data(authority.utf8)))
            let altered = [
                Data([9, 9, 9]), message.replacing(scheme, with: "httpx"),
                message.replacing(host, with: String(authority.dropLast()) + "3"), message.dropLast() + [1],
            ]
            for message in altered {
                let request = try SealedRequest(message: message, key: lab.gateway.key)
                #expect(try await lab.open(request).status == 400)
            }
            let outcomes = await lab.records.at(.gateway).compactMap(\.decrypted?.outcome)
            #expect(outcomes == Array(repeating: "malformed", count: 4))
            #expect(await lab.records.at(.sender).isEmpty)
            #expect(try await lab.open(SealedRequest(message: message, key: lab.gateway.key)).status == 200)
            #expect(await lab.records.at(.sender).count == 1)
        }
    }

    @Test func aConnectionThatSendsNothingIsStillCounted() async throws {
        let connections = Mutex(0)
        let records = Records()
        let relay = try await Relay.start(
            gatewayPort: 9, connected: { connections.withLock { $0 += 1 } }, observe: { await records.append($0) })
        let client = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connect(host: "::1", port: relay.port).get()
        try await client.close()
        let deadline = ContinuousClock.now + .seconds(5)
        while connections.withLock({ $0 }) == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        await relay.stop()
        #expect(connections.withLock { $0 } == 1)
        #expect(await records.at(.relay).isEmpty)
    }

    @Test func malformedDatesNeverReachTheSender() async throws {
        try await withLab { lab async throws in
            let dates = ["yesterday", "Fri, 15 Jan 2027 08:00:49 GMT", "Fri, 15 Jan 2027 08:00:00 GMT arbitrary"]
            for date in dates {
                let message = try SealedRequest.message(path: "/photo/a", authority: authority, date: date)
                #expect(try await lab.open(SealedRequest(message: message, key: lab.gateway.key)).status == 400)
            }
            #expect(await lab.records.at(.sender).isEmpty)
        }
    }

    @Test func concurrentCopiesReachTheOriginJustOnce() async throws {
        try await withLab { lab async throws in
            let request = try lab.seal("/logo/journal")
            async let first = lab.open(request)
            async let second = lab.open(request)
            let replies = try await [first, second]
            #expect(replies.map(\.status).sorted() == [200, 400])
            try checkPNG(#require(replies.first { $0.status == 200 }).body, width: 192, height: 64)
            #expect(try await lab.open(request).status == 400)
            #expect(await lab.records.at(.sender).count == 1)
            #expect(
                await lab.records.at(.gateway).compactMap(\.decrypted?.outcome).sorted() == [
                    "fetched", "replayed", "replayed",
                ])
        }
    }

    @Test func neverEvictsAnUnexpiredKeyToMakeSpace() async throws {
        let current = Mutex(date)
        let clock: @Sendable () -> Date = { current.withLock { $0 } }
        try await withLab(capacity: 1, clock: clock) { lab async throws in
            let first = try lab.seal("/pixel")
            #expect(try await lab.open(first).status == 200)
            current.withLock { $0 = date.addingTimeInterval(300) }
            #expect(try await lab.open(lab.seal("/pixel2")).status == 503)
            #expect(try await lab.open(first).status == 400)
            current.withLock { $0 = date.addingTimeInterval(301) }
            #expect(try await lab.open(lab.seal("/pixel3", at: date.addingTimeInterval(300))).status == 200)
            #expect(await lab.records.at(.sender).map(\.target) == ["/pixel", "/pixel3"])
        }
    }

    @Test func encapsulatesFailuresAndLeavesContentValidationToTheClient() async throws {
        try await withLab { lab async throws in
            for path in ["/redirect", "/large", "/missing"] {
                let result = try await lab.open(lab.seal(path))
                #expect(result.status == 502)
                #expect(result.body.isEmpty)
            }
            let page = try await lab.open(lab.seal("/page"))
            #expect(page.status == 200)
            #expect(String(data: page.body, encoding: .utf8) == "<p>Not an image</p>")
            #expect(await lab.records.at(.sender).map(\.target) == ["/redirect", "/large", "/missing", "/page"])
            await lab.sender.stop()
            #expect(try await lab.open(lab.seal("/photo/dead")).status == 502)
        }
    }

    @Test func cancelledSlowLoadsReleaseSenderConnections() async throws {
        try await withLab { lab async throws in
            let port = lab.sender.ports[0]
            let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/slow", headers: ["Host": authority])
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<32 {
                    group.addTask {
                        await #expect(throws: (any Error).self) {
                            try await LoopbackClient.send(
                                to: port, head: head, limit: 4_000_000, timeout: .seconds(20))
                        }
                    }
                }
                let deadline = ContinuousClock.now + .seconds(10)
                while await lab.records.at(.sender).count < 32 {
                    try #require(ContinuousClock.now < deadline)
                    try await Task.sleep(for: .milliseconds(10))
                }
                group.cancelAll()
            }
            #expect(await lab.records.at(.sender).count == 32)
            #expect(try await lab.open(lab.seal("/pixel")).status == 200)
        }
    }

    @Test func coverAndPhotosHaveTheSameOuterSize() async throws {
        try await withLab { lab async throws in
            let cover = try await lab.open(lab.seal(Cover.path, host: Cover.authority))
            #expect(cover.status == 204)
            #expect(cover.body.isEmpty)
            #expect(await lab.records.at(.sender).isEmpty)
            let first = try await lab.open(lab.seal("/photo/lake?one"))
            let second = try await lab.open(lab.seal("/photo/lake?two"))
            #expect(first.body == second.body)
            #expect(
                await lab.records.at(.relay).map(\.responseBytes)
                    == Array(repeating: Envelope.sealedResponseLengths[0], count: 3))
        }
    }

    @Test func rejectsBadOuterRequestsAndFailsClosedWhenGatewayStops() async throws {
        try await withLab { lab async throws in
            let body = try lab.seal("/photo/one").body
            #expect(try await lab.send(body, route: "/gateway").1.statusCode == 404)
            #expect(try await lab.send(body, type: "text/plain").1.statusCode == 415)
            #expect(try await lab.send(body, method: "PUT").1.statusCode == 405)
            #expect(try await lab.send(Data(count: 8_192)).1.statusCode == 413)
            #expect(await lab.records.at(.gateway).isEmpty)
            await lab.gateway.stop()
            #expect(try await lab.send(body).1.statusCode == 502)
            #expect(await lab.records.at(.sender).isEmpty)
        }
    }
}
