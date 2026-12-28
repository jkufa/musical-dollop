import Foundation
@_spi(Pacing) import MailCore
import PrivateReading

nonisolated enum ClientCommand: Codable, Sendable {
    case connect(relayPort: Int, keyConfiguration: Data)
    case deliver(account: String, mail: SyntheticMail)
    case store(account: String, mail: SyntheticMail)
    case open(account: String, mail: String)
    case settle(account: String)
    case protect(account: String, Protection)
    case releaseRound(account: String)
    case attempt(NetworkAttempt)
}

nonisolated enum NetworkAttempt: Codable, Sendable {
    case connect(address: String, port: Int)
    case lookUp(name: String)

    var succeeds: Bool {
        switch self {
        case .connect(let address, let port): LoopbackProbe.connects(to: address, port: port)
        case .lookUp(let name): LoopbackProbe.resolves(name)
        }
    }
}

nonisolated struct ClientReply: Codable, Sendable {
    var images = 0
    var summary: ImageSummary?
    var reachable: Bool?
    var failure: String?
}

actor ReaderClient {
    private struct Stored {
        let html: ReaderHTML
        let inline: [String: Data]
    }

    private struct Address: Hashable {
        let account: String
        let id: String
    }

    private struct Missing: Error {}

    private var connection: (relay: RelayClient, key: GatewayKey)?
    private var accounts: [String: PrivateImages] = [:]
    private var mail: [Address: Stored] = [:]

    nonisolated static func serve() async throws {
        let client = ReaderClient()
        for try await line in FileHandle.standardInput.bytes.lines {
            let reply: ClientReply
            do {
                reply = try await client.perform(JSONDecoder().decode(ClientCommand.self, from: Data(line.utf8)))
            } catch {
                reply = ClientReply(failure: "\(error)")
            }
            FileHandle.standardOutput.write(try JSONEncoder().encode(reply) + Data("\n".utf8))
        }
    }

    func perform(_ command: ClientCommand) async throws -> ClientReply {
        switch command {
        case .connect(let port, let configuration):
            guard let url = URL(string: "http://[::1]:\(port)/relay") else { throw Missing() }
            connection = (RelayClient(relay: url), try GatewayKey(configuration: configuration))
            return ClientReply()
        case .deliver(let account, let mail):
            try await images(for: account).receive(try store(mail, for: account).html)
            return ClientReply()
        case .store(let account, let mail):
            _ = try store(mail, for: account)
            return ClientReply()
        case .open(let account, let id):
            guard let stored = mail[Address(account: account, id: id)] else { throw Missing() }
            let images = try images(for: account)
            return await ClientReply(
                images: images.open(stored.html.images, inline: stored.inline).count,
                summary: images.summary(for: stored.html))
        case .settle(let account):
            try await images(for: account).settle()
            return ClientReply()
        case .protect(let account, let protection):
            try await images(for: account).protect(protection)
            return ClientReply()
        case .releaseRound(let account):
            try await images(for: account).releaseRound()
            return ClientReply()
        case .attempt(let attempt):
            return ClientReply(reachable: attempt.succeeds)
        }
    }

    private func store(_ item: SyntheticMail, for account: String) throws -> Stored {
        guard let message = item.message(for: account), let markup = SyntheticMail.markup(of: message),
            let html = ReaderHTML.prepare(markup)
        else { throw Missing() }
        let stored = Stored(html: html, inline: message.inlineImages ?? [:])
        mail[Address(account: account, id: item.id)] = stored
        return stored
    }

    private func images(for account: String) throws -> PrivateImages {
        if let existing = accounts[account] { return existing }
        guard let (relay, key) = connection else { throw Missing() }
        let images = PrivateImages(
            recipients: [account], relay: ObliviousRelay(key: key, transport: { try await relay.send($0) }),
            pacing: .released)
        accounts[account] = images
        return images
    }
}

nonisolated enum LoopbackProbe {
    static func connects(to address: String, port: Int) -> Bool {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(address, String(port), &hints, &result) == 0, let info = result?.pointee else { return false }
        defer { freeaddrinfo(result) }
        let socket = socket(info.ai_family, info.ai_socktype, info.ai_protocol)
        guard socket >= 0 else { return false }
        defer { close(socket) }
        return connect(socket, info.ai_addr, info.ai_addrlen) == 0
    }

    static func resolves(_ name: String) -> Bool {
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, nil, &result) == 0 else { return false }
        freeaddrinfo(result)
        return true
    }
}
