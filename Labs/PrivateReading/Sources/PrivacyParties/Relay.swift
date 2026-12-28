import Foundation
import NIOHTTP1
import PrivateReading

public struct Relay: Sendable {
    let server: LoopbackServer
    public var port: Int { server.port }

    public static func start(
        gatewayPort: Int, connected: (@Sendable () async -> Void)? = nil,
        observe: @escaping @Sendable (Sighting) async -> Void
    ) async throws -> Self {
        let server = try await LoopbackServer.start(
            .relay, address: "::1", connected: connected, observe: observe
        ) { request in
            if let rejection = request.rejection(at: "/relay") { return rejection }
            let headers = HTTPHeaders([
                ("Host", "127.0.0.1:\(gatewayPort)"),
                ("Content-Type", Envelope.requestType),
                ("Content-Length", String(request.body.count)),
            ])
            let head = HTTPRequestHead(version: .http1_1, method: .POST, uri: "/gateway", headers: headers)
            do {
                return try await LoopbackClient.send(
                    to: gatewayPort, head: head, body: request.body,
                    limit: Envelope.sealedResponseLengths.max() ?? 0, timeout: .seconds(10))
            } catch {
                return Reply(status: 502)
            }
        }
        return Self(server: server)
    }

    public func stop() async { await server.stop() }
}
