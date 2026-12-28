import Darwin
import Foundation

public enum Sandbox: Sendable {
    case service
    case reader

    func profile(reachablePorts: [Int]) -> String {
        let ports = Set(reachablePorts).sorted().filter { (1...65_535).contains($0) }
        switch self {
        case .service:
            let rules = ports.map { "(allow network-outbound (remote tcp \"localhost:\($0)\"))" }
            return """
                \(Self.denials(""))
                (allow network-bind (local ip "localhost:*"))
                (allow network-inbound (local ip "localhost:*"))
                \(rules.joined(separator: "\n"))
                """
        case .reader:
            let rules = ports.map { "(allow network-outbound (remote tcp6 \"localhost:\($0)\"))" }
            return "\(Self.denials(" (with send-signal SIGKILL)"))\n\(rules.joined(separator: "\n"))"
        }
    }

    private static func denials(_ effect: String) -> String {
        """
        (version 1)
        (allow default)
        (deny network*\(effect))
        (deny mach-lookup (global-name "com.apple.dnssd.service")\(effect))
        """
    }
}

public enum ProcessError: Error {
    case timedOut
    case closed
    case unexpectedEvent
}

public actor SandboxedProcess {
    private let process: Process
    private let input: FileHandle
    private let output: FileHandle
    private var shutdown: Task<Void, Never>?
    private var partial = Data()
    private var lines: [Result<String, ProcessError>] = []
    private var ended = false
    private var waiters: [(id: UUID, continuation: CheckedContinuation<String, Error>)] = []

    private init(process: Process, input: FileHandle, output: FileHandle) {
        self.process = process
        self.input = input
        self.output = output
    }

    deinit {
        if shutdown == nil {
            do { try input.close() } catch { if process.isRunning { process.terminate() } }
        }
    }

    public static func launch(
        executable: URL, arguments: [String], reachablePorts: [Int], sandbox: Sandbox = .service
    ) async throws -> SandboxedProcess {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", sandbox.profile(reachablePorts: reachablePorts), executable.path] + arguments
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let input = stdin.fileHandleForWriting
        guard fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw POSIXError(.EIO) }
        try process.run()
        let child = SandboxedProcess(process: process, input: input, output: stdout.fileHandleForReading)
        await child.read()
        return child
    }

    private func read() {
        let (stream, sink) = AsyncStream<Data>.makeStream()
        output.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
                sink.finish()
            } else {
                sink.yield(bytes)
            }
        }
        Task { [weak self] in
            for await bytes in stream { await self?.append(bytes) }
            await self?.finish()
        }
    }

    private func append(_ bytes: Data) {
        var start = bytes.startIndex
        while let index = bytes[start...].firstIndex(of: 10) {
            partial.append(bytes[start..<index])
            deliver()
            start = index + 1
        }
        partial.append(bytes[start...])
    }

    private func deliver() {
        if partial.last == 13 { partial.removeLast() }
        let line: Result<String, ProcessError> =
            String(data: partial, encoding: .utf8).map { .success($0) } ?? .failure(.unexpectedEvent)
        partial.removeAll(keepingCapacity: true)
        if waiters.isEmpty {
            lines.append(line)
        } else {
            waiters.removeFirst().continuation.resume(with: line)
        }
    }

    private func finish() {
        if !partial.isEmpty { deliver() }
        ended = true
        for waiter in waiters { waiter.continuation.resume(throwing: ProcessError.closed) }
        waiters.removeAll()
    }

    public func send(_ line: String) throws {
        guard shutdown == nil, process.isRunning else { throw ProcessError.closed }
        try input.write(contentsOf: Data((line + "\n").utf8))
    }

    public func receive(timeout: Duration) async throws -> String {
        if !lines.isEmpty { return try lines.removeFirst().get() }
        guard !ended else { throw ProcessError.closed }
        let id = UUID()
        let timer = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            fail(id, error: ProcessError.timedOut)
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiters.append((id, $0)) }
        } onCancel: {
            Task { await self.fail(id, error: CancellationError()) }
        }
    }

    private func fail(_ id: UUID, error: Error) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(throwing: error)
        }
    }

    public func stop() async {
        if let shutdown { return await shutdown.value }
        let task = Task {
            do { try input.close() } catch { if process.isRunning { process.terminate() } }
            await waitForExit()
            if process.isRunning {
                process.terminate()
                await waitForExit()
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        shutdown = task
        await task.value
    }

    public func wasKilled() async -> Bool {
        await waitForExit()
        return !process.isRunning && process.terminationReason == .uncaughtSignal
            && process.terminationStatus == SIGKILL
    }

    private func waitForExit() async {
        let deadline = ContinuousClock.now + .seconds(1)
        while process.isRunning && ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
        }
    }
}
