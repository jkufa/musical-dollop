import Foundation
import PrivateReading

public enum PartyRole: Codable, Sendable {
    case relay(gatewayPort: Int)
    case gateway(origins: [String: Int])
    case sender

    var reachablePorts: [Int] {
        switch self {
        case .relay(let port): [port]
        case .gateway(let origins): Array(origins.values)
        case .sender: []
        }
    }
}

public enum PartyService {
    public static func run(_ role: PartyRole) async throws {
        let writer = Events()
        let observe: @Sendable (Sighting) async -> Void = { observation in
            await writer.record(observation)
        }
        let connected: @Sendable () async -> Void = { await writer.connected() }
        let ready: ServiceEvent
        let stop: @Sendable () async -> Void
        switch role {
        case .relay(let port):
            let relay = try await Relay.start(gatewayPort: port, connected: connected, observe: observe)
            ready = .ready(ports: [relay.port], keyConfiguration: nil)
            stop = relay.stop
        case .gateway(let origins):
            let gateway = try await Gateway.start(origins: origins, connected: connected, observe: observe)
            ready = .ready(ports: [gateway.port], keyConfiguration: gateway.key.configuration)
            stop = gateway.stop
        case .sender:
            let sender = try await SenderOrigin.start(connected: connected, observe: observe)
            ready = .ready(ports: sender.ports, keyConfiguration: nil)
            stop = sender.stop
        }
        do {
            try await writer.announce(ready)
            for try await line in FileHandle.standardInput.bytes.lines {
                if let number = Int(line) { try await writer.send(.flushed(number)) }
            }
        } catch {
            await stop()
            throw error
        }
        await stop()
    }
}

private actor Events {
    private var early: [(Sighting, CheckedContinuation<Void, Never>)]? = []

    func announce(_ ready: ServiceEvent) throws {
        let pending = early ?? []
        early = nil
        defer { for (_, waiter) in pending { waiter.resume() } }
        try send(ready)
        for (event, _) in pending { try send(.observed(event)) }
    }

    func record(_ observation: Sighting) async {
        if early != nil {
            await withCheckedContinuation { early?.append((observation, $0)) }
            return
        }
        do { try send(.observed(observation)) } catch { exit(EXIT_FAILURE) }
    }

    func connected() {
        do { try send(.connected) } catch { exit(EXIT_FAILURE) }
    }

    func send(_ event: ServiceEvent) throws {
        var data = try JSONEncoder().encode(event)
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
    }
}

public actor PartyProcess {
    public let ports: [Int]
    public let keyConfiguration: Data?
    public private(set) var connections = 0
    private let process: SandboxedProcess
    private var records: [Sighting] = []
    private var serial = 0
    private var pending: Task<[Sighting], Error>?

    private init(process: SandboxedProcess, ports: [Int], keyConfiguration: Data?) {
        self.process = process
        self.ports = ports
        self.keyConfiguration = keyConfiguration
    }

    public static func launch(_ role: PartyRole, executable: URL) async throws -> PartyProcess {
        guard let json = String(data: try JSONEncoder().encode(role), encoding: .utf8) else {
            throw ProcessError.unexpectedEvent
        }
        let process = try await SandboxedProcess.launch(
            executable: executable, arguments: ["party", json], reachablePorts: role.reachablePorts)
        do {
            let line = try await process.receive(timeout: .seconds(20))
            guard case .ready(let ports, let key) = try JSONDecoder().decode(ServiceEvent.self, from: Data(line.utf8))
            else { throw ProcessError.unexpectedEvent }
            return PartyProcess(process: process, ports: ports, keyConfiguration: key)
        } catch {
            await process.stop()
            throw error
        }
    }

    public func observations() async throws -> [Sighting] {
        try await observations(timeout: .seconds(10))
    }

    public func drain() async throws -> [Sighting] {
        _ = try await observations()
        defer { records = [] }
        return records
    }

    func observations(timeout: Duration) async throws -> [Sighting] {
        serial += 1
        let number = serial
        let task = Task { [pending] in
            _ = await pending?.result
            return try await flush(number, timeout: timeout)
        }
        pending = task
        defer { if serial == number { pending = nil } }
        return try await task.value
    }

    private func flush(_ number: Int, timeout: Duration) async throws -> [Sighting] {
        let deadline = ContinuousClock.now + timeout
        try await process.send(String(number))
        while ContinuousClock.now < deadline {
            let line = try await process.receive(timeout: ContinuousClock.now.duration(to: deadline))
            switch try JSONDecoder().decode(ServiceEvent.self, from: Data(line.utf8)) {
            case .connected: connections += 1
            case .observed(let record): records.append(record)
            case .flushed(let earlier) where earlier < number: continue
            case .flushed(number): return records
            default: throw ProcessError.unexpectedEvent
            }
        }
        throw ProcessError.timedOut
    }

    public func stop() async { await process.stop() }
}
