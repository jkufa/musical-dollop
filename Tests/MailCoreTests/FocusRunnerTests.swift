import Foundation
import Synchronization
import Testing

@testable import MailCore

@Suite(.serialized, .timeLimit(.minutes(1)))
struct FocusRunnerTests {
    private struct Classifier: FocusClassifier {
        let answer: @Sendable (FocusRequest) throws -> FocusPrediction

        func classify(_ request: FocusRequest) throws -> FocusPrediction {
            try answer(request)
        }
    }

    private actor SuspendedClassifier: FocusClassifier {
        private(set) var calls: [String] = []
        private let arrivals = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var released = false

        func classify(_ request: FocusRequest) async -> FocusPrediction {
            calls.append(request.message.id)
            arrivals.continuation.yield(calls.count)
            if !released { await withCheckedContinuation { waiting.append($0) } }
            return FocusPrediction(category: "Digest", importance: 0.01)
        }

        func waitForCalls(_ count: Int) async throws {
            if calls.count < count {
                for await total in arrivals.stream where total >= count { break }
            }
            try #require(calls.count == count)
        }

        func release() {
            released = true
            for completion in waiting { completion.resume() }
            waiting.removeAll()
        }
    }

    private let low = Classifier { _ in FocusPrediction(category: "Digest", importance: 0.01) }
    private let high = Classifier { _ in FocusPrediction(category: nil, importance: 0.99) }
    private let offline = Classifier { _ in throw FocusFailure.offline }

    private func message(_ id: Int) -> FocusMessage {
        FocusMessage(
            id: "mail-\(id)", threadID: "conversation-\(id)", sender: "Synthetic sender",
            address: "sample@example.invalid", subject: "Digest \(id)", text: "Sample text", kind: "weekly")
    }

    @Test func independentDeadlineIncludesQueuedMailAndIgnoresLateAnswers() async throws {
        let start = ContinuousClock.now
        let now = Mutex(start)
        let alarm = AsyncStream<Void>.makeStream()
        let clock = FocusClock(
            now: { now.withLock { $0 } },
            sleep: { deadline in
                for await _ in alarm.stream {
                    #expect(deadline == start + .milliseconds(4_800))
                    return
                }
                throw CancellationError()
            })
        let runner = try FocusRunner(space: .work, categories: ["Digest"], clock: clock)
        let blocked = SuspendedClassifier()
        let mail = (1...10).map(message)
        let operation = Task { try await runner.ingest(mail, using: blocked) }
        try await blocked.waitForCalls(4)
        now.withLock { $0 += .seconds(4) }
        let duplicate = try await runner.ingest(mail, using: high)
        #expect(duplicate.items.count == 10)
        #expect(!duplicate.items.contains { !$0.pending })
        now.withLock { $0 += .milliseconds(800) }
        alarm.continuation.yield()
        let timeout = try await operation.value
        #expect(timeout.items.allSatisfy { !$0.pending && $0.inFocus && $0.failure == .timeout })
        #expect(timeout.items.allSatisfy { $0.elapsedMS == 4_800 })
        #expect(await blocked.calls.count == 4)
        #expect(await runner.diagnostics.count == 10)
        let restored = try await runner.recover(using: low)
        await blocked.release()
        #expect(restored.offer?.threadIDs.count == 10)
        #expect(!restored.items.contains { !$0.inFocus })
        #expect(await runner.diagnostics.count == 20)
    }

    @Test(arguments: [4_999, 5_000, 5_001])
    func responseChecksDeadlineEvenWhenTimerHasNotRun(_ elapsed: Int) async throws {
        let now = Mutex(ContinuousClock.now)
        let clock = FocusClock(now: { now.withLock { $0 } })
        let runner = try FocusRunner(space: .work, categories: ["Digest"], clock: clock)
        let classifier = Classifier { _ in
            now.withLock { $0 += .milliseconds(elapsed) }
            return FocusPrediction(category: "Digest", importance: 0.01)
        }
        let snapshot = try await runner.ingest([message(1)], using: classifier)
        let item = try #require(snapshot.items.first)
        #expect(item.elapsedMS == elapsed)
        #expect(item.inFocus == (elapsed >= 5_000))
        #expect(item.failure == (elapsed >= 5_000 ? .timeout : nil))
        #expect(await runner.diagnostics.count == 1)
    }

    @Test func deadlineCrossedDuringWriteRollsBackTheExclusion() throws {
        let store = try FocusStore(url: nil, space: .work)
        let mail = message(1)
        var pending = FocusInbox(categories: ["Digest"])
        pending.insert(mail)
        try store.save(pending)
        var proposed = pending
        let item = try #require(pending.items.first)
        let prediction = FocusPrediction(category: "Digest", importance: 0.01)
        proposed.resolve(mail.id, revision: item.revision, result: .success(prediction), elapsedMS: 4_999)
        #expect(proposed.items.first?.reason == .model)
        #expect(throws: FocusFailure.timeout) {
            try store.save(proposed) { false }
        }
        #expect(try store.load() == pending)
    }

    @Test func pendingIsDurableBeforeDispatchAndSnapshotExpiresItAfterSleep() async throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let url = folder.appending(path: "focus.sqlite")
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        let now = Mutex(ContinuousClock.now)
        let runner = try FocusRunner(
            url: url, space: .work, categories: ["Digest"], clock: FocusClock(now: { now.withLock { $0 } }))
        let blocked = SuspendedClassifier()
        let operation = Task { try await runner.ingest([message(1)], using: blocked) }
        try await blocked.waitForCalls(1)
        let reader = try FocusStore(url: url, space: .work)
        #expect(try reader.load()?.items.first?.pending == true)
        now.withLock { $0 += .seconds(60) }
        let awakened = await runner.snapshot()
        #expect(awakened.items.first?.failure == .timeout)
        #expect(try reader.load() == awakened)
        await blocked.release()
        #expect(try await operation.value == awakened)
    }

    @Test func restartRecoversPendingAndPersistsReviewUndoAndSeparateSpaces() async throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        let url = folder.appending(path: "focus.sqlite")
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        var pending = FocusInbox(categories: ["Digest"])
        pending.insert(message(1))
        try FocusStore(url: url, space: .work).save(pending)
        let personal = try FocusRunner(url: url, space: .personal, categories: ["Travel"])
        let untouched = try await personal.ingest([message(1)], using: high)
        do {
            let work = try FocusRunner(url: url, space: .work, categories: [])
            let snapshot = await work.snapshot()
            #expect(snapshot.categories == ["Digest"])
            #expect(snapshot.items.first?.failure == .timeout)
            #expect(snapshot.items.first?.inFocus == true)
            #expect(await work.diagnostics.first?.phase == .restart)
            let recovered = try await work.recover(using: low)
            #expect(recovered.items.first?.inFocus == true)
            #expect(recovered.offer?.threadIDs == ["conversation-1"])
        }
        do {
            let work = try FocusRunner(url: url, space: .work, categories: [])
            let offer = try #require(await work.snapshot().offer)
            let cleaned = try await work.apply(.cleanup(offer))
            #expect(cleaned.items.first?.inFocus == false)
        }
        let work = try FocusRunner(url: url, space: .work, categories: ["Original"])
        #expect(await work.snapshot().canUndo)
        #expect(try await work.apply(.undo).items.first?.inFocus == true)
        let reset = try await work.reset()
        #expect(reset.items.isEmpty)
        #expect(reset.categories == ["Original"])
        #expect(try FocusStore(url: url, space: .work).load() == reset)
        #expect(try FocusStore(url: url, space: .personal).load() == untouched)
    }

    @Test func resetAndEditInvalidateOldRequestsEvenWhenIdentifiersRepeat() async throws {
        let runner = try FocusRunner(space: .work, categories: ["Digest"])
        let blocked = SuspendedClassifier()
        let original = Task { try await runner.ingest([message(1), message(2)], using: blocked) }
        try await blocked.waitForCalls(2)
        let corrected = try await runner.apply(.setFocus(message(1).id, true))
        #expect(corrected.items.last?.reason == .manual)
        let reset = try await runner.reset()
        #expect(try await original.value == reset)
        let replacement = try await runner.ingest([message(1), message(2)], using: high)
        await blocked.release()
        let barrier = SuspendedClassifier()
        let later = Task { try await runner.ingest((3...6).map(message), using: barrier) }
        try await barrier.waitForCalls(4)
        await barrier.release()
        let final = try await later.value
        #expect(Array(final.items.suffix(2)) == replacement.items)
        #expect(await runner.diagnostics.count == 6)
    }

    @Test func resetStopsQueuedRetriesAndFreesTheRecoverySlot() async throws {
        let runner = try FocusRunner(space: .work, categories: ["Digest"])
        _ = try await runner.ingest((1...3).map(message), using: offline)
        let blocked = SuspendedClassifier()
        let original = Task { try await runner.recover(using: blocked) }
        try await blocked.waitForCalls(1)
        let reset = try await runner.reset()
        #expect(try await original.value == reset)

        _ = try await runner.ingest([message(3)], using: offline)
        let replacement = SuspendedClassifier()
        let recovery = Task { try await runner.recover(using: replacement) }
        try await replacement.waitForCalls(1)
        await blocked.release()
        await replacement.release()
        let reviewed = try await recovery.value
        #expect(reviewed.offer?.threadIDs == [message(3).threadID])
        #expect(await blocked.calls.count == 1)
        #expect(await runner.diagnostics.count == 2)
    }

    @Test func cancelledWorkersLeaveRoomForNewMailUntilAllEightAreStuck() async throws {
        let now = Mutex(ContinuousClock.now)
        let clock = FocusClock(now: { now.withLock { $0 } })
        let runner = try FocusRunner(space: .work, categories: ["Digest"], clock: clock)
        let blocked = SuspendedClassifier()
        let first = Task { try await runner.ingest((1...4).map(message), using: blocked) }
        try await blocked.waitForCalls(4)
        now.withLock { $0 += .seconds(5) }
        let expired = await runner.snapshot()
        #expect(try await first.value == expired)
        #expect(expired.items.allSatisfy { $0.failure == .timeout })

        let live = try await runner.ingest([message(5)], using: high)
        #expect(live.items.first?.reason == .model)
        let second = Task { try await runner.ingest((6...9).map(message), using: blocked) }
        try await blocked.waitForCalls(8)
        let reset = try await runner.reset()
        #expect(try await second.value == reset)
        let exhausted = try await runner.ingest([message(1)], using: high)
        let fallback = try #require(exhausted.items.first)
        #expect(fallback.failure == .overloaded && fallback.inFocus && !fallback.pending)
        #expect(fallback.elapsedMS == 0)
        #expect(try await runner.recover(using: high) == exhausted)
        #expect(await runner.diagnostics.count == 1)

        await blocked.release()
        let deadline = ContinuousClock.now + .seconds(2)
        var restored = exhausted
        while restored.items.first?.failure == .overloaded && .now < deadline {
            try await Task.sleep(for: .milliseconds(2))
            restored = try await runner.recover(using: high)
        }
        #expect(restored.items.first?.reason == .model)
        #expect(restored.items.first?.importance == 0.99)
        #expect(await runner.diagnostics.count == 2)
    }

    @Test(arguments: [false, true])
    func matchingSiblingCorrectionInvalidatesOnlyRelevantPredictions(recovering: Bool) async throws {
        let runner = try FocusRunner(space: .work, categories: ["Digest"])
        _ = try await runner.ingest([message(1)], using: low)
        let other = FocusMessage(
            id: "other", threadID: "another", sender: "Sample", address: message(1).address,
            subject: "Update", text: "Sample text", kind: "monthly")
        let mail = [other, message(2)]
        if recovering { _ = try await runner.ingest(mail, using: offline) }
        let blocked = SuspendedClassifier()
        let operation = Task {
            if recovering { return try await runner.recover(using: blocked) }
            return try await runner.ingest(mail, using: blocked)
        }
        try await blocked.waitForCalls(recovering ? 1 : 2)
        _ = try await runner.apply(.setFocus(message(1).id, true))
        await blocked.release()
        let result = try await operation.value
        let sibling = try #require(result.items.first { $0.id == message(2).id })
        #expect(sibling.inFocus && sibling.failure == .unavailable)
        #expect(sibling.category == nil && sibling.importance == nil)
        let unrelated = try #require(result.items.first { $0.id == other.id })
        #expect(unrelated.category == "Digest" && unrelated.failure == nil)
        #expect(unrelated.inFocus == recovering)
        #expect(result.offer?.threadIDs == (recovering ? [other.threadID] : nil))
        #expect(await runner.diagnostics.count == (recovering ? 5 : 3))
    }

    @Test func serialRecoveryMeasuresEachRetryFromDispatch() async throws {
        let now = Mutex(ContinuousClock.now)
        let clock = FocusClock(now: { now.withLock { $0 } })
        let runner = try FocusRunner(space: .work, categories: ["Digest"], clock: clock)
        _ = try await runner.ingest((1...3).map(message), using: offline)
        let slow = Classifier { _ in
            now.withLock { $0 += .seconds(3) }
            return FocusPrediction(category: "Digest", importance: 0.01)
        }
        let reviewed = try await runner.recover(using: slow)
        #expect(reviewed.offer?.threadIDs.count == 3)
        #expect(reviewed.items.allSatisfy { $0.elapsedMS == 3_000 && $0.failure == nil && $0.inFocus })
        let retries = await runner.diagnostics.filter { $0.phase == .recovery }
        #expect(retries.map(\.elapsedMS) == [3_000, 3_000, 3_000])
    }

    @Test func stalledRetryExpiresAloneAndReleasesTheRecoverySlot() async throws {
        let start = ContinuousClock.now
        let now = Mutex(start)
        let alarm = AsyncStream<Void>.makeStream()
        let clock = FocusClock(
            now: { now.withLock { $0 } },
            sleep: { deadline in
                if deadline == start + .seconds(5) {
                    for await _ in alarm.stream { return }
                    throw CancellationError()
                }
                try await Task.sleep(until: deadline, clock: .continuous)
            })
        let runner = try FocusRunner(space: .work, categories: ["Digest"], clock: clock)
        _ = try await runner.ingest((1...3).map(message), using: offline)
        let blocked = SuspendedClassifier()
        let recovery = Task { try await runner.recover(using: blocked) }
        try await blocked.waitForCalls(1)
        now.withLock { $0 += .seconds(5) }
        alarm.continuation.yield()
        try await blocked.waitForCalls(2)
        let midway = await runner.snapshot()
        #expect(midway.items.first?.failure == .timeout)
        #expect(midway.items.first?.elapsedMS == 5_000)
        #expect(midway.items.dropFirst().allSatisfy { $0.failure == .offline })
        #expect(await runner.diagnostics.count == 4)
        await blocked.release()
        let reviewed = try await recovery.value
        #expect(reviewed.items.first == midway.items.first)
        #expect(reviewed.offer?.threadIDs.count == 2)
        #expect(await runner.diagnostics.count == 6)
    }

    @Test func queuedArrivalsTakeTheNextSlotBeforeRecovery() async throws {
        let now = Mutex(ContinuousClock.now)
        let clock = FocusClock(now: { now.withLock { $0 } })
        let runner = try FocusRunner(space: .work, categories: ["Digest"], clock: clock)
        _ = try await runner.ingest((1...3).map(message), using: offline)
        let retries = SuspendedClassifier()
        let recovery = Task { try await runner.recover(using: retries) }
        try await retries.waitForCalls(1)
        let live = SuspendedClassifier()
        let arrivals = Task { try await runner.ingest((4...7).map(message), using: live) }
        try await live.waitForCalls(3)
        await retries.release()
        try await live.waitForCalls(4)
        #expect(await retries.calls.count == 1)
        now.withLock { $0 += .seconds(6) }
        let expired = await runner.snapshot()
        #expect(expired.items.prefix(4).allSatisfy { $0.failure == .timeout })
        #expect(expired.items.suffix(2).allSatisfy { $0.failure == .offline })
        #expect(try await arrivals.value == expired)
        let reviewed = try await recovery.value
        #expect(reviewed.offer?.threadIDs.count == 3)
        #expect(reviewed.items.suffix(3).allSatisfy { $0.elapsedMS == 0 })
        await live.release()
    }

    @Test func recoveryKeepsOneWorkerAndSkipsEditedAndAlreadyClaimedMail() async throws {
        let runner = try FocusRunner(space: .work, categories: ["Digest"])
        _ = try await runner.ingest((1...5).map(message), using: offline)
        _ = try await runner.apply(.settle(message(1).threadID))
        _ = try await runner.apply(.remind(message(2).id))
        let blocked = SuspendedClassifier()
        let recovery = Task { try await runner.recover(using: blocked) }
        try await blocked.waitForCalls(1)
        let duplicate = try await runner.recover(using: high)
        #expect(duplicate.offer == nil)
        let live = try await runner.ingest([message(6)], using: high)
        #expect(live.items.first?.reason == .model)
        let current = try #require(await blocked.calls.first)
        _ = try await runner.apply(.setCategory(current, "Digest"))
        try await blocked.waitForCalls(2)
        await blocked.release()
        let reviewed = try await recovery.value
        #expect(reviewed.offer?.threadIDs.count == 2)
        #expect(reviewed.items.first { $0.id == current }?.inFocus == true)
        #expect(await blocked.calls.count == 3)
        #expect(try await runner.recover(using: high) == reviewed)
    }

    @Test func diagnosticsOmitMailAndErrorDetailsAndRetainOnlyRecentDecisions() async throws {
        struct ProviderError: Error { let details: String }
        let runner = try FocusRunner(space: .work, categories: ["Digest"])
        let unknown = Classifier { _ in throw ProviderError(details: "Synthetic provider response") }
        _ = try await runner.ingest([message(1)], using: unknown)
        let events = await runner.diagnostics
        #expect(events.first?.failure == .unavailable)
        let data = try JSONEncoder().encode(events)
        let report = try #require(String(data: data, encoding: .utf8))
        for field in ["Synthetic", "Digest", "mail-", "conversation-", "sample@", "weekly", "Sample text"] {
            #expect(!report.contains(field))
        }
        let rule = FocusRule(address: message(1).address, category: "Digest", include: false)
        _ = try await runner.apply(.addRule(rule))
        _ = try await runner.ingest((2...270).map(message), using: unknown)
        let recent = await runner.diagnostics
        #expect(recent.count == 256)
        #expect(recent.allSatisfy { $0.reason == .rule && $0.categorized && !$0.inFocus })
        let encoded = try #require(String(data: JSONEncoder().encode(recent), encoding: .utf8))
        #expect(!encoded.contains(rule.id.uuidString))
        #expect(!encoded.contains("Digest"))
    }
}
