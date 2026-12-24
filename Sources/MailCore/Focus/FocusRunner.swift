import Foundation

public struct FocusDiagnostic: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case arrival, recovery, restart
    }

    public let phase: Phase
    public let reason: FocusReason
    public let failure: FocusFailure?
    public let inFocus: Bool
    public let categorized: Bool
    public let elapsedMS: Double?

    init(_ item: FocusItem, phase: Phase, elapsedMS: Double?) {
        self.phase = phase
        reason = item.reason
        failure = item.failure
        inFocus = item.inFocus
        categorized = item.category != nil
        self.elapsedMS = elapsedMS
    }
}

struct FocusClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (ContinuousClock.Instant) async throws -> Void = { deadline in
        try await Task.sleep(until: deadline, tolerance: .zero, clock: .continuous)
    }
}

public actor FocusRunner {
    private struct Batch {
        let phase: FocusDiagnostic.Phase
        let classifier: any FocusClassifier
        let completion: CheckedContinuation<FocusInbox, any Error>
        var window: Window?
    }

    private struct Attempt: Hashable {
        let batch: UUID
        let id: String
        let revision: Int
    }

    private struct Window {
        let retry: Attempt?
        let start: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
        let timer: Task<Void, Never>
    }

    private let store: FocusStore
    private let categories: [String]
    private let clock: FocusClock
    private var inbox: FocusInbox
    private var batches: [UUID: Batch] = [:]
    private var attempts: [Attempt] = []
    private var workers: [Attempt: Task<Void, Never>] = [:]
    private var retired: Set<Attempt> = []
    private static let workerLimit = 4
    private static let outstandingLimit = 8
    private static let commitReserve = Duration.milliseconds(200)
    private static let diagnosticLimit = 256
    public private(set) var diagnostics: [FocusDiagnostic] = []

    public init(url: URL? = nil, space: MailSpace, categories: [String]) throws {
        try self.init(url: url, space: space, categories: categories, clock: FocusClock())
    }

    init(url: URL? = nil, space: MailSpace, categories: [String], clock: FocusClock) throws {
        let store = try FocusStore(url: url, space: space)
        self.store = store
        self.categories = categories
        self.clock = clock
        var restored = try store.load() ?? FocusInbox(categories: categories)
        let pending = restored.items.filter(\.pending)
        if !pending.isEmpty {
            for item in pending {
                restored.resolve(
                    item.id, revision: item.revision, result: .failure(.timeout), elapsedMS: FocusItem.deadlineMS)
            }
            try store.save(restored)
            let ids = Set(pending.map(\.id))
            diagnostics = restored.items.filter { ids.contains($0.id) }.prefix(Self.diagnosticLimit).map { item in
                FocusDiagnostic(item, phase: .restart, elapsedMS: nil)
            }
        }
        inbox = restored
    }

    public func snapshot() -> FocusInbox {
        schedule()
        return inbox
    }

    public func ingest(_ messages: [FocusMessage], using classifier: any FocusClassifier) async throws -> FocusInbox {
        let start = clock.now()
        expireOverdue()
        var next = inbox
        for message in messages { next.insert(message) }
        let count = next.items.count - inbox.items.count
        guard count > 0 else { return snapshot() }
        try persist(next)
        let arrivals = next.items.prefix(count)
        record(arrivals.filter { !$0.pending }, phase: .arrival, start: start)
        return try await run(arrivals.filter(\.pending), receivedAt: start, using: classifier)
    }

    public func recover(using classifier: any FocusClassifier) async throws -> FocusInbox {
        expireOverdue()
        let active = Set(attempts.map(\.id))
        let eligible = inbox.items.filter { item in
            !item.pending && item.failure != nil && !active.contains(item.id) && inbox.request(for: item.id) != nil
        }
        return try await run(eligible, using: classifier)
    }

    public func apply(_ action: FocusAction) throws -> FocusInbox {
        expireOverdue()
        var next = inbox
        next.apply(action)
        try persist(next)
        let stale = attempts.filter { attempt in
            !next.items.contains { $0.id == attempt.id && $0.revision == attempt.revision }
        }
        for attempt in stale { remove(attempt) }
        return snapshot()
    }

    public func reset() throws -> FocusInbox {
        try persist(FocusInbox(categories: categories))
        diagnostics.removeAll()
        for id in batches.keys { finish(id) }
        return inbox
    }

    private func persist(_ next: FocusInbox) throws {
        do {
            try store.save(next)
            inbox = next
        } catch {
            schedule()
            throw error
        }
    }

    private func run(
        _ items: [FocusItem], receivedAt: ContinuousClock.Instant? = nil,
        using classifier: any FocusClassifier
    ) async throws -> FocusInbox {
        guard !items.isEmpty else { return snapshot() }
        let id = UUID()
        return try await withCheckedThrowingContinuation { completion in
            batches[id] = Batch(
                phase: receivedAt == nil ? .recovery : .arrival, classifier: classifier, completion: completion,
                window: receivedAt.map { window(for: id, start: $0) })
            attempts += items.map { Attempt(batch: id, id: $0.id, revision: $0.revision) }
            schedule()
        }
    }

    private func window(for id: UUID, start: ContinuousClock.Instant, retry: Attempt? = nil) -> Window {
        let deadline = start + .milliseconds(FocusItem.deadlineMS)
        let alarm = retry == nil ? deadline - Self.commitReserve : deadline
        let timer = Task {
            do {
                try await clock.sleep(alarm)
                try Task.checkCancellation()
            } catch { return }
            fallback(id)
            schedule()
        }
        return Window(retry: retry, start: start, deadline: deadline, timer: timer)
    }

    private func nextAttempt() -> Attempt? {
        if let arrival = attempts.first(where: { workers[$0] == nil && batches[$0.batch]?.phase == .arrival }) {
            return arrival
        }
        guard !batches.values.contains(where: { $0.window?.retry != nil }) else { return nil }
        return attempts.first { workers[$0] == nil }
    }

    private func schedule() {
        expireOverdue()
        while workers.count < Self.workerLimit, workers.count + retired.count < Self.outstandingLimit,
            let attempt = nextAttempt(), let batch = batches[attempt.batch]
        {
            guard let request = inbox.request(for: attempt.id) else {
                remove(attempt)
                continue
            }
            let budget = batch.window ?? window(for: attempt.batch, start: clock.now(), retry: attempt)
            batches[attempt.batch]?.window = budget
            dispatch(attempt, request: request, deadline: budget.deadline, using: batch.classifier)
        }
        guard retired.count == Self.outstandingLimit else { return }
        for (id, batch) in batches {
            if batch.phase == .arrival {
                fallback(id, failure: .overloaded)
            } else {
                finish(id)
            }
        }
    }

    private func dispatch(
        _ attempt: Attempt, request: FocusRequest, deadline: ContinuousClock.Instant,
        using classifier: any FocusClassifier
    ) {
        workers[attempt] = Task { [weak self, clock] in
            let result: Result<FocusPrediction, FocusFailure>
            do {
                try Task.checkCancellation()
                guard clock.now() < deadline else { throw FocusFailure.timeout }
                result = .success(try await classifier.classify(request))
            } catch {
                result = .failure(error as? FocusFailure ?? .unavailable)
            }
            await self?.received(result, for: attempt, examples: request.examples)
        }
    }

    private func received(
        _ result: Result<FocusPrediction, FocusFailure>, for attempt: Attempt, examples: [FocusExample]
    ) {
        defer { schedule() }
        if retired.remove(attempt) != nil { return }
        guard workers.removeValue(forKey: attempt) != nil, let batch = batches[attempt.batch],
            let budget = batch.window
        else { return }
        guard clock.now() < budget.deadline else { return fallback(attempt.batch) }
        let decision = result.flatMap { prediction in
            inbox.request(for: attempt.id)?.examples == examples ? .success(prediction) : .failure(.unavailable)
        }
        do {
            let next = resolving([attempt], result: decision, start: budget.start)
            try store.save(next) { clock.now() < budget.deadline }
            guard clock.now() < budget.deadline else { return fallback(attempt.batch) }
            inbox = next
            record(next.items.filter { $0.id == attempt.id }, phase: batch.phase, start: budget.start)
            remove(attempt)
        } catch FocusFailure.timeout {
            fallback(attempt.batch)
        } catch {
            fallback(attempt.batch, failure: .unavailable, storageError: error)
        }
    }

    private func resolving(
        _ jobs: [Attempt], result: Result<FocusPrediction, FocusFailure>, start: ContinuousClock.Instant
    ) -> FocusInbox {
        var next = inbox
        let elapsed = Int((clock.now() - start) / .milliseconds(1))
        for job in jobs {
            next.resolve(job.id, revision: job.revision, result: result, elapsedMS: elapsed)
        }
        return next
    }

    private func expireOverdue() {
        for (id, batch) in batches {
            if let budget = batch.window, clock.now() >= budget.deadline { fallback(id) }
        }
    }

    private func fallback(_ id: UUID, failure: FocusFailure = .timeout, storageError: (any Error)? = nil) {
        guard let batch = batches[id], let budget = batch.window else { return }
        let jobs = budget.retry.map { [$0] } ?? attempts.filter { $0.batch == id }
        inbox = resolving(jobs, result: .failure(failure), start: budget.start)
        var problem = storageError
        if problem == nil {
            do { try store.save(inbox) } catch { problem = error }
        }
        let ids = Set(jobs.map(\.id))
        record(inbox.items.filter { ids.contains($0.id) }, phase: batch.phase, start: budget.start)
        if let retry = budget.retry, problem == nil {
            remove(retry)
        } else {
            finish(id, error: problem)
        }
    }

    private func retire(_ attempt: Attempt) {
        guard let worker = workers.removeValue(forKey: attempt) else { return }
        retired.insert(attempt)
        worker.cancel()
    }

    private func remove(_ attempt: Attempt) {
        retire(attempt)
        if batches[attempt.batch]?.window?.retry == attempt {
            batches[attempt.batch]?.window?.timer.cancel()
            batches[attempt.batch]?.window = nil
        }
        attempts.removeAll { $0 == attempt }
        if !attempts.contains(where: { $0.batch == attempt.batch }) { finish(attempt.batch) }
    }

    private func finish(_ id: UUID, error: (any Error)? = nil) {
        guard let batch = batches.removeValue(forKey: id) else { return }
        batch.window?.timer.cancel()
        for attempt in attempts where attempt.batch == id { retire(attempt) }
        attempts.removeAll { $0.batch == id }
        if let error {
            batch.completion.resume(throwing: error)
        } else {
            batch.completion.resume(returning: inbox)
        }
    }

    private func record(_ items: [FocusItem], phase: FocusDiagnostic.Phase, start: ContinuousClock.Instant) {
        let elapsed = (clock.now() - start) / .milliseconds(1)
        diagnostics += items.map { FocusDiagnostic($0, phase: phase, elapsedMS: elapsed) }
        if diagnostics.count > Self.diagnosticLimit {
            diagnostics.removeFirst(diagnostics.count - Self.diagnosticLimit)
        }
    }
}
