import Foundation

public enum MailProvider: String, Codable, CaseIterable, Sendable {
    case gmail = "Gmail"
    case iCloud = "iCloud"

    public var space: MailSpace { self == .gmail ? .work : .personal }
}

public enum ProviderError: Error, Equatable {
    case authentication, offline, malformed, invalidAddress, refused, uncertain, cancelled, configuration
}

public struct RemoteMessage: Sendable, Equatable {
    public let id: String
    public let threadID: String?
    public let raw: Data
    public let unread: Bool
    public let date: Date?
    public let sent: Bool?
    public let inInbox: Bool

    public init(
        id: String, threadID: String? = nil, raw: Data, unread: Bool, date: Date? = nil,
        sent: Bool? = false, inInbox: Bool = true
    ) {
        self.id = id
        self.threadID = threadID
        self.raw = raw
        self.unread = unread
        self.date = date
        self.sent = sent
        self.inInbox = inInbox
    }
}

public struct OutgoingMail: Sendable {
    public let from: String
    public let recipients: [String]
    public let raw: Data
    public let threadID: String?

    public init(from: String, recipients: [String], raw: Data, threadID: String? = nil) {
        self.from = from
        self.recipients = recipients
        self.raw = raw
        self.threadID = threadID
    }
}

public protocol MailProviderClient: Sendable {
    func inbox(limit: Int) async throws -> [RemoteMessage]
    func submit(_ mail: OutgoingMail) async throws
    func submit(_ mail: OutgoingMail, alias: String?) async throws
}

extension MailProviderClient {
    public func submit(_ mail: OutgoingMail, alias: String?) async throws {
        guard alias == nil else { throw ProviderError.invalidAddress }
        try await submit(mail)
    }
}
