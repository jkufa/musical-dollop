import Foundation

extension FocusRule: FocusEffect {}

extension FocusMessage {
    var hasContent: Bool {
        complete && text.contains { !$0.isWhitespace }
    }

    func matches(_ candidate: String) -> Bool {
        !address.isEmpty && address.caseInsensitiveCompare(candidate) == .orderedSame
    }

    func matches(_ example: FocusExample) -> Bool {
        kind == example.kind && matches(example.address)
    }
}

extension FocusItem {
    static let deadlineMS = 5_000
    private static let maximumLowScore = 0.2
    private static let minimumHighScore = 0.8

    var needsClassification: Bool { pending || recovery == .retry }

    init(_ message: FocusMessage, rules: [FocusRule], categories: [String]) {
        let matches = rules.reversed().filter { message.matches($0.address) }
        let specific = matches.filter { $0.kind != nil && $0.kind == message.kind }
        let ordered = specific + matches.filter { $0.kind == nil }
        let effects = FocusEffects(ordered)
        let category = effects.category?.category
        let include = effects.focus?.include
        let needsCategory = category == nil && !categories.isEmpty
        let pending = message.hasContent && (include == nil || needsCategory)
        self.init(
            message: message,
            category: category,
            inFocus: include ?? !pending,
            reason: include == nil ? (pending ? .pending : .uncertain) : .rule,
            pending: pending
        )
    }

    mutating func resolve(
        _ result: Result<FocusPrediction, FocusFailure>, elapsedMS: Int, categories: [String]
    ) {
        pending = false
        revision += 1
        self.elapsedMS = elapsedMS
        let timelyResult = elapsedMS >= Self.deadlineMS ? .failure(.timeout) : result
        switch timelyResult {
        case .failure(let error):
            failure = error
            recovery = .retry
            if reason != .rule {
                reason = .fallback
                inFocus = true
            }
        case .success(let prediction):
            failure = nil
            let example = prediction.appliedExample.flatMap { message.matches($0) ? $0 : nil }
            if category == nil, let predicted = prediction.category, categories.contains(predicted) {
                category = predicted
                if example?.category == predicted { learnedCategory = predicted }
            }
            if reason == .rule {
                recovery = nil
            } else {
                learnedFocus = example?.include
                decide(prediction.importance)
            }
        }
    }

    private mutating func decide(_ score: Double?) {
        let recovering = recovery == .retry
        recovery = nil
        guard let score, (0...1).contains(score) else {
            reason = .uncertain
            inFocus = true
            return
        }
        importance = score
        if score <= Self.maximumLowScore {
            inFocus = recovering
            reason = recovering ? .fallback : .model
            recovery = recovering ? .suggested : nil
        } else {
            inFocus = true
            reason = score >= Self.minimumHighScore ? .model : .uncertain
        }
    }

    mutating func setVisibility(_ include: Bool, reason: FocusReason) {
        pending = false
        recovery = nil
        failure = nil
        self.reason = reason
        inFocus = include
    }

    mutating func correctCategory(_ category: String?) {
        self.category = category
        pending = false
        recovery = nil
        failure = nil
        learnedCategory = nil
        if reason == .pending {
            reason = .uncertain
            inFocus = true
        }
    }
}
