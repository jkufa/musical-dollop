import Foundation
import Testing

struct RestartsStoppedRunLoop: SuiteTrait, TestScoping {
    private let timeForLateEvents = Duration.seconds(1)

    func provideScope(
        for _: Test, testCase _: Test.Case?, performing tests: @Sendable () async throws -> Void
    ) async throws {
        let loop = await RestartingRunLoop()
        try await loop.start()
        let result: Result<Void, any Error>
        do {
            try await tests()
            result = .success(try await Task.sleep(for: timeForLateEvents))
        } catch { result = .failure(error) }
        let servedToTheEnd = await loop.finish()
        #expect(servedToTheEnd, "The tests outlasted their run loop")
        try result.get()
    }
}

extension Trait where Self == RestartsStoppedRunLoop {
    static var restartsStoppedRunLoop: Self { Self() }
}

@MainActor
private final class RestartingRunLoop {
    enum Failure: Error { case alreadyRunning, startupTimedOut }
    private enum State { case starting, serving, ended }

    private static var running = false
    private let startLimit: CFTimeInterval
    private let limit: CFTimeInterval
    private var state = State.starting
    private var deadline: TimeInterval = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var finished: CheckedContinuation<Void, Never>?

    init(startLimit: CFTimeInterval = 10, limit: CFTimeInterval = 300) {
        self.startLimit = startLimit
        self.limit = limit
    }

    func start() async throws {
        guard !Self.running else { throw Failure.alreadyRunning }
        Self.running = true
        await withCheckedContinuation { started in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
                self.deadline = self.now + self.startLimit
                started.resume()
                self.run()
                Self.running = false
                self.state = .ended
                self.finished?.resume()
                self.finished = nil
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        guard state == .starting, now < deadline else { throw Failure.startupTimedOut }
        deadline = now + limit
        state = .serving
    }

    func finish() async -> Bool {
        guard state == .serving, now < deadline else { return false }
        await withCheckedContinuation { ended in
            finished = ended
            state = .ended
        }
        return true
    }

    private func run() {
        while state != .ended {
            let remaining = deadline - now
            guard remaining > 0, CFRunLoopRunInMode(.defaultMode, min(remaining, 0.05), false) != .finished else {
                return
            }
        }
    }
}
