import Foundation
import MailCore

enum JevState: Equatable {
    case ready, requesting, unchanged
    case failed(String)
    case suggested(UUID, MailSuggestion)
}

enum JevField {
    case category, focus
}

@Observable
final class JevReview {
    private struct Job {
        let target: MailTarget
        let manual: Bool
        let id = UUID()
    }

    private enum Entry {
        case requested(UUID, reportOutcome: Bool)
        case answered(UUID, FocusRequest, FocusPrediction)
        case finished(JevState)
    }

    let settings: JevSettings
    private let classifier: any FocusClassifier
    private(set) var problem: String?
    private var entries: [MailTarget: Entry] = [:]
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var workers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var failureCount = 0

    init(settings: JevSettings, classifier: (any FocusClassifier)? = nil) {
        self.settings = settings
        self.classifier = classifier ?? settings.classifier()
        settings.onChange = { [weak self] in self?.reset() }
    }

    func reset() {
        for worker in workers.values { worker.cancel() }
        workers.removeAll()
        queue.removeAll()
        entries.removeAll()
        problem = nil
        paused = false
        failureCount = 0
    }

    func refreshed(_ workspace: Workspace, previous: AccountMail, consent: Date?) {
        guard let since = settings.enabledSince, consent == since else { return }
        let mail = workspace.session.mail
        entries = entries.filter { target, _ in
            mail.thread(target.thread)?.messages.contains { $0.id == target.message } == true
        }
        guard !paused else { return }
        for target in mail.newSuggestionTargets(since: since, comparedTo: previous)
        where entries[target] == nil {
            let job = Job(target: target, manual: false)
            entries[target] = .requested(job.id, reportOutcome: false)
            queue.append(job)
        }
        dispatch(in: workspace)
    }

    func ask(_ target: MailTarget, in workspace: Workspace) {
        let job = Job(target: target, manual: true)
        entries[target] = .requested(job.id, reportOutcome: true)
        queue.insert(job, at: 0)
        dispatch(in: workspace)
    }

    func suggestion(_ target: MailTarget, in workspace: Workspace) -> JevState? {
        guard case .answered(let id, let request, let prediction) = entries[target],
            let change = workspace.session.mail.suggestion(
                for: target, request: request, prediction: prediction, categories: workspace.categoryNames)
        else { return nil }
        return .suggested(id, change)
    }

    func state(_ target: MailTarget, in workspace: Workspace) -> JevState? {
        if let proposal = suggestion(target, in: workspace) { return proposal }
        guard workspace.session.mail.suggestionRequest(for: target, categories: workspace.categoryNames) != nil
        else { return nil }
        switch entries[target] {
        case .requested: return .requesting
        case .finished(let state): return state
        default: return .ready
        }
    }

    func request(for target: MailTarget) -> UUID? {
        guard case .requested(let id, _) = entries[target] else { return nil }
        return id
    }

    func join(_ target: MailTarget) {
        guard case .requested(let id, false) = entries[target] else { return }
        entries[target] = .requested(id, reportOutcome: true)
    }

    func consume(_ field: JevField, for target: MailTarget) {
        guard case .answered(let id, let request, let prediction) = entries[target] else { return }
        let remaining = FocusPrediction(
            category: field == .category ? nil : prediction.category,
            importance: field == .focus ? nil : prediction.importance)
        entries[target] =
            remaining.category == nil && remaining.importance == nil
            ? .finished(.ready) : .answered(id, request, remaining)
    }

    private func dispatch(in workspace: Workspace) {
        guard let since = settings.enabledSince, workspace.connection?.disconnected == false else { return }
        while workers.count < 4, !queue.isEmpty {
            let job = queue.removeFirst()
            guard case .requested(job.id, _) = entries[job.target] else { continue }
            guard
                let request = workspace.session.mail.suggestionRequest(
                    for: job.target, categories: workspace.categoryNames, automaticSince: job.manual ? nil : since)
            else {
                resolve(job, with: nil, in: workspace)
                continue
            }
            let startedAfter = failureCount
            workers[job.id] = Task { [weak self, weak workspace, classifier] in
                let result: Result<FocusPrediction, FocusFailure>
                do {
                    try Task.checkCancellation()
                    result = .success(try await classifier.classify(request))
                } catch {
                    result = .failure(error as? FocusFailure ?? .unavailable)
                }
                guard !Task.isCancelled, let self, let workspace else { return }
                workers[job.id] = nil
                if case .requested(job.id, let reportOutcome) = entries[job.target] {
                    if case .success = result, startedAfter == failureCount, job.manual || !paused {
                        problem = nil
                        paused = false
                    }
                    finish(job, request: request, result: result, reportOutcome: reportOutcome, in: workspace)
                }
                dispatch(in: workspace)
            }
        }
    }

    private func resolve(_ job: Job, with entry: Entry?, in workspace: Workspace) {
        guard case .requested(job.id, _) = entries[job.target] else { return }
        entries[job.target] = entry
        workspace.suggestionResolved(job.id, for: job.target)
    }

    private func finish(
        _ job: Job, request: FocusRequest, result: Result<FocusPrediction, FocusFailure>,
        reportOutcome: Bool, in workspace: Workspace
    ) {
        switch result {
        case .success(let prediction):
            let change = workspace.session.mail.suggestion(
                for: job.target, request: request, prediction: prediction, categories: workspace.categoryNames)
            if let change {
                let proposed = FocusPrediction(
                    category: change.category, importance: change.removeFromFocus ? prediction.importance : nil)
                resolve(job, with: .answered(job.id, request, proposed), in: workspace)
            } else {
                resolve(job, with: .finished(reportOutcome ? .unchanged : .ready), in: workspace)
            }
        case .failure(let failure):
            let reason = failure.suggestionIssue
            resolve(job, with: .finished(reportOutcome ? .failed(reason) : .ready), in: workspace)
            if failure == .invalid { return }
            failureCount += 1
            if !paused || job.manual { problem = reason }
            if failure == .unauthorized || failure == .credits { paused = true }
            for queued in queue where !queued.manual {
                guard case .requested(queued.id, let joined) = entries[queued.target] else { continue }
                resolve(queued, with: joined ? .finished(.failed(reason)) : nil, in: workspace)
            }
            queue.removeAll { !$0.manual }
        }
    }
}

extension FocusFailure {
    fileprivate var suggestionIssue: String {
        switch self {
        case .unauthorized: "Check your Jev API key in Accounts. Automatic requests paused."
        case .credits: "Jev credits are exhausted. Automatic requests paused."
        case .rateLimited, .overloaded, .unavailable: "Suggestions are unavailable. Try again later."
        case .offline: "You’re offline. Try again when you’re connected."
        case .timeout: "Suggestions took too long. Try again."
        case .invalid: "Delight couldn’t suggest a change for this message."
        }
    }
}
