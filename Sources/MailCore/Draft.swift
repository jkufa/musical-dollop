import Foundation

public struct Draft: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let space: MailSpace
    public let threadID: Int?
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
        id = UUID()
        self.space = space
        threadID = thread?.id
        recipient = thread?.latest.address ?? ""
        copies = all ? thread?.latest.copies.joined(separator: ", ") ?? "" : ""
        subject = thread.map { "Re: " + $0.subject } ?? ""
    }

    public var ready: Bool {
        !recipient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var preview: String {
        let words = body.split(whereSeparator: \.isWhitespace).prefix(10)
        return words.isEmpty ? (subject.isEmpty ? "New message" : subject) : words.joined(separator: " ")
    }
}

public struct MessagePreview: Codable, Sendable {
    public let space: MailSpace
    public let recipient: String
    public let copies: String
    public let blindCopies: String
    public let body: String
    public let attachmentNames: [String]

    public init(_ draft: Draft) {
        space = draft.space
        recipient = draft.recipient
        copies = draft.copies
        blindCopies = draft.blindCopies
        body = draft.body
        attachmentNames = draft.attachments?.map(\.name) ?? []
    }
}

public struct Attachment: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let data: Data
}

public struct DraftFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> [Draft] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Draft].self, from: Data(contentsOf: url))
    }

    public func save(_ drafts: [Draft]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(drafts).write(to: url, options: .atomic)
    }
}
