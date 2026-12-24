import Foundation

public struct FocusMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let threadID: String
    public let sender: String
    public let address: String
    public let subject: String
    public let text: String
    public let kind: String?
    public let complete: Bool

    public init(
        id: String, threadID: String, sender: String, address: String, subject: String, text: String,
        kind: String? = nil, complete: Bool = true
    ) {
        self.id = id
        self.threadID = threadID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? id : threadID
        self.sender = sender
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        self.subject = subject
        self.text = text
        self.kind = kind
        self.complete = complete
    }
}

public struct FocusRule: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let address: String
    public let kind: String?
    public let category: String?
    public let include: Bool?

    public init(
        id: UUID = UUID(), address: String, kind: String? = nil, category: String? = nil, include: Bool? = nil
    ) {
        self.id = id
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kind = kind
        self.category = category
        self.include = include
    }
}

public struct FocusExample: Codable, Equatable, Sendable {
    public let kind: String
    public let address: String
    public let category: String?
    public let include: Bool?

    public init(kind: String, address: String, category: String? = nil, include: Bool? = nil) {
        self.kind = kind
        self.address = address
        self.category = category
        self.include = include
    }
}

public struct FocusRequest: Codable, Equatable, Sendable {
    public let message: FocusMessage
    public let categories: [String]
    public let examples: [FocusExample]
    public let context: [FocusMessage]

    public init(
        message: FocusMessage, categories: [String], examples: [FocusExample] = [], context: [FocusMessage] = []
    ) {
        self.message = message
        self.categories = categories
        self.examples = examples
        self.context = context
    }
}

public struct FocusPrediction: Codable, Equatable, Sendable {
    public let category: String?
    public let importance: Double?
    public let appliedExample: FocusExample?

    public init(category: String?, importance: Double?, appliedExample: FocusExample? = nil) {
        self.category = category
        self.importance = importance.flatMap { (0...1).contains($0) ? $0 : nil }
        self.appliedExample = appliedExample
    }
}

public protocol FocusClassifier: Sendable {
    func classify(_ request: FocusRequest) async throws -> FocusPrediction
}

public enum FocusFailure: String, Error, Codable, Sendable {
    case offline, timeout, unavailable, invalid, unauthorized, credits, rateLimited, overloaded
}

public enum FocusReason: String, Codable, Sendable {
    case pending, model, uncertain, rule, manual, fallback, reminder, settled
}

public struct FocusItem: Identifiable, Codable, Equatable, Sendable {
    enum Recovery: String, Codable, Sendable {
        case retry, suggested
    }

    public var id: String { message.id }
    public let message: FocusMessage
    public internal(set) var category: String?
    public internal(set) var inFocus: Bool
    public internal(set) var reason: FocusReason
    public internal(set) var failure: FocusFailure?
    public internal(set) var importance: Double?
    public internal(set) var learnedFocus: Bool?
    public internal(set) var learnedCategory: String?
    public internal(set) var elapsedMS: Int?
    public internal(set) var pending: Bool
    public internal(set) var revision: Int
    var recovery: Recovery?

    public init(
        message: FocusMessage, category: String? = nil, inFocus: Bool = false, reason: FocusReason = .pending,
        failure: FocusFailure? = nil, importance: Double? = nil, elapsedMS: Int? = nil, pending: Bool = true,
        revision: Int = 0
    ) {
        self.message = message
        self.category = category
        self.inFocus = inFocus
        self.reason = reason
        self.failure = failure
        self.importance = importance
        self.elapsedMS = elapsedMS
        self.pending = pending
        self.revision = revision
    }
}

public struct FocusOffer: Codable, Equatable, Sendable {
    public let threadIDs: [String]
    let inboxID: UUID
    let revisions: [String: [String: Int]]
}

public enum FocusAction: Equatable, Sendable {
    case setFocus(String, Bool)
    case setCategory(String, String?)
    case settle(String, revisions: [String: Int]? = nil)
    case remind(String)
    case addRule(FocusRule)
    case deleteRule(UUID)
    case addCategory(String)
    case cleanup(FocusOffer)
    case dismiss(FocusOffer)
    case undo
}
