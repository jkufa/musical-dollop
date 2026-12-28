import Foundation

public struct Draft: Codable, Equatable, Sendable, Identifiable {
    struct ReplyContext: Codable, Equatable, Sendable {
        let messageID: Int?
        let internetMessageID: String?
        let referenceIDs: [String]
        let providerThreadID: String?

        init(_ message: MailMessage) {
            messageID = message.id
            internetMessageID = message.internetMessageID
            providerThreadID = message.providerThreadID
            let prior = message.referenceIDs ?? []
            referenceIDs = prior.count > 20 ? [prior[0]] + prior.suffix(19) : prior
        }
    }

    let replyContext: ReplyContext?
    public private(set) var id: UUID
    public let space: MailSpace
    public let threadID: Int?
    public var from: String?
    public var recipient: String
    public var copies: String
    public var blindCopies = ""
    public var subject: String
    public var body = ""
    public var caret = 0
    public var attachments: [Attachment]?

    public mutating func attach(name: String, data: Data) throws {
        guard !name.isEmpty, data.count <= 5_000_000 - (attachments ?? []).reduce(0, { $0 + $1.data.count })
        else { throw MailStoreError.invalidChange }
        attachments = (attachments ?? []) + [Attachment(id: UUID(), name: name, data: data)]
    }

    public init(space: MailSpace, replyingTo thread: MailThread? = nil, all: Bool = false) {
        self.init(space: space, thread: thread, parent: thread?.latest, all: all)
    }

    public init?(space: MailSpace, replyingTo thread: MailThread, messageID: Int, all: Bool = false) {
        guard let parent = thread.messages.first(where: { $0.id == messageID }) else { return nil }
        self.init(space: space, thread: thread, parent: parent, all: all)
    }

    private init(space: MailSpace, thread: MailThread?, parent: MailMessage?, all: Bool) {
        id = UUID()
        self.space = space
        threadID = thread?.id
        replyContext = parent.map(ReplyContext.init)
        recipient = parent?.replyAddress ?? parent?.address ?? ""
        copies = all ? parent?.copies.joined(separator: ", ") ?? "" : ""
        subject = thread.map { $0.subject.lowercased().hasPrefix("re:") ? $0.subject : "Re: " + $0.subject } ?? ""
    }

    public func replies(to message: MailMessage, in thread: MailThread) -> Bool {
        guard threadID == thread.id else { return false }
        if let id = replyContext?.messageID { return id == message.id }
        if let id = replyContext?.internetMessageID { return id == message.internetMessageID }
        return false
    }

    public func duplicate() -> Draft {
        var copy = self
        copy.id = UUID()
        return copy
    }

    package enum RequiredField { case recipient, body }

    package var missingField: RequiredField? {
        if recipient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .recipient }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .body }
        return nil
    }

    public var ready: Bool { missingField == nil }

    public var preview: String {
        let words = body.split(maxSplits: 10, whereSeparator: \.isWhitespace).prefix(10)
        guard words.isEmpty else { return words.joined(separator: " ") }
        let known = [subject.isBlank ? nil : subject, attachmentCount].compactMap(\.self)
        return known.isEmpty ? "New message" : known.joined(separator: " · ")
    }

    public var detail: String {
        guard body.isBlank else { return body }
        let isEmpty = [recipient, copies, blindCopies, subject].allSatisfy(\.isBlank)
        return attachmentCount ?? (isEmpty ? "Empty draft" : "No message text")
    }

    private var attachmentCount: String? {
        guard let count = attachments?.count, count > 0 else { return nil }
        return count == 1 ? "1 attachment" : "\(count) attachments"
    }
}

extension String {
    fileprivate var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

public struct MessagePreview: Codable, Sendable {
    public let space: MailSpace
    public let from: String?
    public let recipient: String
    public let copies: String
    public let blindCopies: String
    public let body: String
    public let attachmentNames: [String]

    public init(_ draft: Draft, attachmentNames: [String]? = nil) {
        space = draft.space
        from = draft.from
        recipient = draft.recipient
        copies = draft.copies
        blindCopies = draft.blindCopies
        body = draft.body
        self.attachmentNames = attachmentNames ?? draft.attachments?.map(\.name) ?? []
    }
}

public struct Attachment: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let data: Data
}
