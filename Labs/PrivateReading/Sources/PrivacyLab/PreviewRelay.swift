import Foundation
import MailApp
import MailCore
import Network
import Observation
import PrivateReading

nonisolated struct RelayConfiguration: Sendable {
    private struct File: Decodable {
        let relay: String
        let keyConfiguration: String
    }

    struct Invalid: LocalizedError, CustomStringConvertible {
        let description: String
        var errorDescription: String? { description }
    }

    let url: URL
    let key: GatewayKey

    static func selected(arguments: [String], bundled: Any?) throws -> Self? {
        let options = arguments.dropFirst().drop(while: { $0 == "preview" })
        if options.contains("--relay") || arguments.dropFirst().first == "preview" && !options.isEmpty {
            guard options.count == 2, options.first == "--relay", let path = options.last, !path.isEmpty else {
                throw Invalid(description: "Usage: PrivacyLab preview [--relay FILE]")
            }
            return try Self(file: URL(filePath: path))
        }
        guard let bundled else { return nil }
        guard let path = bundled as? String, !path.isEmpty else {
            throw Invalid(description: "The preview’s relay file path is invalid.")
        }
        return try Self(file: URL(filePath: path))
    }

    init(file: URL) throws {
        guard let data = try? Data(contentsOf: file) else {
            throw Invalid(description: "Couldn’t read the relay file.")
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else {
            throw Invalid(description: "The relay JSON needs strings for relay and keyConfiguration.")
        }
        guard let url = Self.relayURL(file.relay) else {
            throw Invalid(
                description: "Use HTTPS without credentials or fragments. HTTP requires 127.0.0.1 or [::1].")
        }
        guard let bytes = Data(base64Encoded: file.keyConfiguration),
            let key = try? GatewayKey(configuration: bytes),
            (try? SealedRequest(path: Cover.path, authority: Cover.authority, date: .now, key: key)) != nil
        else {
            throw Invalid(description: "Use a supported gateway keyConfiguration encoded in Base64.")
        }
        self.url = url
        self.key = key
    }

    private static func relayURL(_ address: String) -> URL? {
        guard let parts = URLComponents(string: address, encodingInvalidCharacters: false),
            let scheme = parts.scheme?.lowercased(), let host = parts.encodedHost,
            parts.percentEncodedUser == nil, parts.percentEncodedPassword == nil, parts.percentEncodedFragment == nil,
            !host.isEmpty, !host.contains("%"),
            !host.hasPrefix("[") || IPv6Address(String(host.dropFirst().dropLast())) != nil,
            scheme == "https" || (scheme == "http" && ["127.0.0.1", "[::1]"].contains(host))
        else { return nil }
        let port = parts.rangeOfPort.flatMap { parts.string?[$0] } ?? ""
        return port.isEmpty || UInt16(port) ?? 0 > 0 ? parts.url : nil
    }
}

actor PreviewRelay: ImageRelay {
    private var relay: ObliviousRelay?
    private var directPort: Int?
    private(set) var problem: String?

    nonisolated func carries(_ image: RemoteImage) -> Bool {
        SealedRequest.fits(path: image.path, authority: image.authority)
    }

    func request(_ image: RemoteImage?, at date: Date) async throws -> RelayReply {
        guard let relay else { throw ImageRelayError.unsent }
        do {
            return try await relay.request(image, at: date)
        } catch {
            if !Task.isCancelled {
                problem =
                    "A relay request failed and won’t be repeated. Redirects aren’t followed. Nothing loaded directly."
            }
            throw error
        }
    }

    func connect(url: URL, key: GatewayKey) {
        let client = RelayClient(relay: url)
        relay = ObliviousRelay(key: key) { try await client.send($0) }
        problem = nil
    }

    func disconnect() {
        relay = nil
        problem = nil
    }

    func direct(to port: Int?) { directPort = port }

    func load(_ sources: [String], inline: [String: Data]) async -> [Int: ReaderImage] {
        await ReaderImages.load(sources, inline: inline) { [directPort] url, _ in
            guard let directPort else { return nil }
            return await DirectLoad.fetch(url, port: directPort)
        }
    }
}

@Observable
final class PreviewServices {
    let relay = PreviewRelay()
    let configuration: RelayConfiguration?
    private let executable: URL
    private var sender: Service?
    private var gateway: Service?
    private var forwarder: Service?
    private(set) var running = false
    private(set) var clickedLink: URL?

    init(executable: URL, configuration: RelayConfiguration? = nil) {
        self.executable = executable
        self.configuration = configuration
    }

    var note: String {
        let warning = "This development relay doesn’t hide you from whoever runs it."
        if configuration == nil { return "\(warning) Every party runs on this Mac." }
        return "\(warning) The gateway refuses .example hosts unless it maps them. Direct loading is off."
    }

    func images(schedule: FetchSchedule, secrets: (any ImageCacheSecrets)? = nil) -> PreviewImages {
        let direct: PreviewImages.DirectLoad = { [relay] in await relay.load($0, inline: $1) }
        return PreviewImages(
            relay: relay, schedule: schedule, note: note, secrets: secrets,
            direct: configuration == nil ? direct : nil,
            openLink: { [weak self] url in self?.clickedLink = url })
    }

    func clearLink() {
        clickedLink = nil
    }

    func start() async throws {
        guard !running else { return }
        do {
            if let configuration {
                await relay.connect(url: configuration.url, key: configuration.key)
            } else {
                try await startLocal()
            }
            running = true
        } catch {
            await shutdown()
            throw error
        }
    }

    private func startLocal() async throws {
        if sender == nil {
            let sender = try await Service.launch(.sender, executable: executable)
            self.sender = sender
            await relay.direct(to: sender.ports.last)
            gateway = try await Service.launch(
                .gateway(origins: Demo.origins(port: sender.ports[0])), executable: executable)
        }
        guard let gateway, let bytes = await gateway.process.keyConfiguration else {
            throw Demo.Failure(reason: "The gateway has no key.")
        }
        let key = try GatewayKey(configuration: bytes)
        let service = try await Service.launch(.relay(gatewayPort: gateway.ports[0]), executable: executable)
        forwarder = service
        guard let url = URL(string: "http://[::1]:\(service.ports[0])/relay") else {
            throw Demo.Failure(reason: "The relay has no address.")
        }
        await relay.connect(url: url, key: key)
    }

    func stopRelay() async {
        await relay.disconnect()
        await forwarder?.stop()
        forwarder = nil
        running = false
    }

    func shutdown() async {
        await relay.direct(to: nil)
        await stopRelay()
        await gateway?.stop()
        await sender?.stop()
        gateway = nil
        sender = nil
    }

    func drain() async throws -> Ledger {
        let observed = Ledger(
            relay: try await forwarder?.drain() ?? [], gateway: try await gateway?.drain() ?? [],
            sender: try await sender?.drain() ?? [])
        let connections = await [
            forwarder?.process.connections ?? 0, gateway?.process.connections ?? 0, sender?.process.connections ?? 0,
        ]
        return Ledger(
            relay: observed.relay, gateway: observed.gateway, sender: observed.sender, connections: connections)
    }
}
