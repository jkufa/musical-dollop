import Foundation
import PrivateReading
import Testing

@testable import PrivacyParties

private final class TestBundle: NSObject {}

struct ProcessTests {
    @Test func linesSurviveTimeoutAndPipeBoundaries() async throws {
        let process = try await SandboxedProcess.launch(
            executable: URL(filePath: "/bin/cat"), arguments: [], reachablePorts: [])
        await #expect(throws: ProcessError.self) { try await process.receive(timeout: .milliseconds(10)) }
        let message = String(repeating: "☀️", count: 90_000)
        try await process.send(message)
        try await process.send("next")
        let received = try await process.receive(timeout: .seconds(2))
        #expect(received == message)
        #expect(try await process.receive(timeout: .seconds(1)) == "next")
        await process.stop()
        await process.stop()
        await #expect(throws: ProcessError.self) { try await process.receive(timeout: .seconds(1)) }
    }

    @Test(arguments: [
        (Sandbox.reader, ["-z", "::1"], true, false), (.reader, ["-z", "::1"], false, true),
        (.reader, ["-z", "127.0.0.1"], true, true), (.reader, ["-u", "-z", "::1"], true, true),
        (.reader, ["-l", "::1"], true, true), (.service, ["-z", "127.0.0.1"], false, false),
    ])
    func theReaderSandboxKillsEverythingButTheRelayRoute(
        _ sandbox: Sandbox, _ arguments: [String], _ allowed: Bool, _ killed: Bool
    ) async throws {
        let server = try await LoopbackServer.start(
            .sender, address: "::1", observe: { _ in await Task.yield() }, respond: { _ in Reply(status: 204) })
        let process = try await SandboxedProcess.launch(
            executable: URL(filePath: "/usr/bin/nc"), arguments: arguments + [String(server.port)],
            reachablePorts: allowed ? [server.port] : [], sandbox: sandbox)
        #expect(await process.wasKilled() == killed)
        await process.stop()
        await server.stop()
    }

    @Test func childExitsBeforeReady() async {
        await #expect(throws: ProcessError.self) {
            try await PartyProcess.launch(.sender, executable: URL(filePath: "/usr/bin/true"))
        }
    }

    @Test func lateAcknowledgementDoesNotSatisfyOrBreakTheNextFlush() async throws {
        let executable = Bundle(for: TestBundle.self).bundleURL.deletingLastPathComponent().appending(
            path: "PrivacyLab")
        let sender = try await PartyProcess.launch(.sender, executable: executable)
        do {
            await #expect(throws: ProcessError.self) { try await sender.observations(timeout: .zero) }
            let port = try #require(await sender.ports.first)
            let url = try #require(URL(string: "http://127.0.0.1:\(port)/pixel"))
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            _ = try await session.data(from: url)
            #expect(try await sender.observations().map(\.target) == ["/pixel"])
            #expect(try await sender.observations().count == 1)
        } catch {
            await sender.stop()
            throw error
        }
        await sender.stop()
    }

    @Test func sandboxedRoundTrip() async throws {
        let executable = Bundle(for: TestBundle.self).bundleURL.deletingLastPathComponent().appending(
            path: "PrivacyLab")
        let sender = try await PartyProcess.launch(.sender, executable: executable)
        var children = [sender]
        do {
            #expect(await sender.ports.count == 2)
            let origin = try #require(await sender.ports.first)
            let gateway = try await PartyProcess.launch(
                .gateway(origins: ["images.example": origin]), executable: executable)
            children.append(gateway)
            let port = try #require(await gateway.ports.first)
            let relay = try await PartyProcess.launch(.relay(gatewayPort: port), executable: executable)
            children.append(relay)
            let key = try GatewayKey(configuration: #require(await gateway.keyConfiguration))
            let relayPort = try #require(await relay.ports.first)
            let client = try RelayClient(relay: #require(URL(string: "http://[::1]:\(relayPort)/relay")))
            #expect(try await sender.observations().isEmpty)
            let request = try SealedRequest(path: "/photo/lake", authority: "images.example", date: .now, key: key)
            let start = ContinuousClock.now
            let response = try await client.send(request.body)
            #expect(start.duration(to: .now) >= .milliseconds(250))
            #expect(try request.open(response).status == 200)
            #expect(try await relay.observations().map(\.body) == [request.body])
            #expect(try await gateway.observations().first?.decrypted?.outcome == "fetched")
            async let first = sender.observations()
            async let second = sender.observations()
            let records = try await [first, second]
            #expect(records.map { $0.map(\.target) } == [["/photo/lake"], ["/photo/lake"]])
        } catch {
            for child in children.reversed() { await child.stop() }
            throw error
        }
        for child in children.reversed() { await child.stop() }
    }
}
