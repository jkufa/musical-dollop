import Foundation
import PrivacyParties
import PrivateReading

nonisolated struct Service: Sendable {
    let process: PartyProcess
    let ports: [Int]

    static func launch(_ role: PartyRole, executable: URL) async throws -> Service {
        let process = try await PartyProcess.launch(role, executable: executable)
        return Service(process: process, ports: await process.ports)
    }

    func observations() async throws -> [Sighting] { try await process.observations() }
    func drain() async throws -> [Sighting] { try await process.drain() }
    func stop() async { await process.stop() }
}

nonisolated struct Demo: Sendable {
    struct Failure: Error { let reason: String }

    let sender: Service
    let gateway: Service
    let relay: Service
    private let reader: SandboxedProcess
    private let executable: URL

    static var executable: URL {
        get throws {
            guard let url = Bundle.main.executableURL else { throw Failure(reason: "No executable") }
            return url
        }
    }

    static func origins(port: Int) -> [String: Int] {
        [SyntheticMail.newsletterImages: port, SyntheticMail.receiptImages: port]
    }

    static func launch(executable: URL) async throws -> Demo {
        let sender = try await Service.launch(.sender, executable: executable)
        let gateway = try await Service.launch(
            .gateway(origins: origins(port: sender.ports[0])), executable: executable)
        let relay = try await Service.launch(.relay(gatewayPort: gateway.ports[0]), executable: executable)
        guard let configuration = await gateway.process.keyConfiguration else { throw Failure(reason: "No key") }
        let reader = try await launchReader(executable, relay: relay)
        let demo = Demo(sender: sender, gateway: gateway, relay: relay, reader: reader, executable: executable)
        try await demo.client(.connect(relayPort: relay.ports[0], keyConfiguration: configuration))
        return demo
    }

    private static func launchReader(_ executable: URL, relay: Service) async throws -> SandboxedProcess {
        try await SandboxedProcess.launch(
            executable: executable, arguments: ["client"], reachablePorts: relay.ports, sandbox: .reader)
    }

    func stop() async {
        await reader.stop()
        await relay.stop()
        await gateway.stop()
        await sender.stop()
    }

    func ledger() async throws -> Ledger {
        let seen = Ledger(
            relay: try await relay.observations(), gateway: try await gateway.observations(),
            sender: try await sender.observations())
        let connections = await [
            relay.process.connections, gateway.process.connections, sender.process.connections,
        ]
        return Ledger(relay: seen.relay, gateway: seen.gateway, sender: seen.sender, connections: connections)
    }

    func ledger(once ready: (Ledger) -> Bool) async throws -> Ledger {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            let current = try await ledger()
            if ready(current) { return current }
            try await Task.sleep(for: .milliseconds(20))
        }
        return try await ledger()
    }

    func fetchDelay(for account: String, since start: Ledger) async throws -> TimeInterval {
        let due = Date.now
        try await client(.releaseRound(account: account))
        let traffic = try await ledger { $0.since(start).counts.allSatisfy { $0 >= 4 } }.since(start)
        let delays = traffic.relay.map { $0.date.timeIntervalSince(due) }
        return delays.allSatisfy { $0 >= 0 } ? delays.max() ?? .infinity : .infinity
    }

    func killsReader(attempting attempt: NetworkAttempt) async throws -> Bool {
        let bait = try await Self.launchReader(executable, relay: relay)
        do {
            _ = try await Self.exchange(.attempt(attempt), with: bait)
        } catch ProcessError.closed {
            return await bait.wasKilled()
        } catch {
            await bait.stop()
            throw error
        }
        await bait.stop()
        return false
    }

    private static func exchange(_ command: ClientCommand, with reader: SandboxedProcess) async throws -> ClientReply {
        guard let line = String(bytes: try JSONEncoder().encode(command), encoding: .utf8) else {
            throw Failure(reason: "Unreadable command")
        }
        try await reader.send(line)
        let answer = try await reader.receive(timeout: .seconds(30))
        return try JSONDecoder().decode(ClientReply.self, from: Data(answer.utf8))
    }

    @discardableResult
    func client(_ command: ClientCommand) async throws -> ClientReply {
        let reply: ClientReply
        do {
            reply = try await Self.exchange(command, with: reader)
        } catch ProcessError.closed {
            let killed = await reader.wasKilled()
            throw Failure(reason: killed ? "The reader tried a connection other than the relay." : "The reader quit.")
        }
        if let failure = reply.failure { throw Failure(reason: failure) }
        return reply
    }

    func deliver(_ mail: [SyntheticMail], to account: String) async throws {
        for item in mail { try await client(.deliver(account: account, mail: item)) }
    }

    func finishRound(_ account: String) async throws {
        try await client(.releaseRound(account: account))
        try await client(.settle(account: account))
    }

    func open(_ mail: SyntheticMail, for account: String) async throws -> ClientReply {
        try await client(.open(account: account, mail: mail.id))
    }

    func reopenWithoutDelivery(_ mail: SyntheticMail, for account: String) async throws -> ClientReply {
        try await client(.store(account: account, mail: mail))
        return try await open(mail, for: account)
    }

    func sendToGateway(_ sealed: Data) async throws -> Int {
        guard let url = URL(string: "http://127.0.0.1:\(gateway.ports[0])/gateway") else {
            throw Failure(reason: "No gateway")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Envelope.requestType, forHTTPHeaderField: "Content-Type")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        return try await session.upload(for: request, from: sealed).0.count
    }
}
