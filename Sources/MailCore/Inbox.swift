import Foundation

public enum MessageBody: Equatable, Codable, Sendable {
    case plain(String)
    case html(String)
}

struct MailOrder: Codable, Comparable, Sendable {
    let date: Date?
    let position: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        switch (lhs.date, rhs.date) {
        case (nil, .some): true
        case (.some, nil): false
        case (let left?, let right?) where left != right: left < right
        default: lhs.position > rhs.position
        }
    }
}

public struct MailMessage: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let sender: String
    public let address: String
    public let timestamp: String
    public let body: MessageBody
    public let inlineImages: [String: Data]?
    public let bodyText: String?
    public let deliveredTo: String?
    public let copies: [String]
    public let replyAddress: String?
    public let remoteID: String?
    public let providerThreadID: String?
    public let internetMessageID: String?
    public let referenceIDs: [String]?
    let order: MailOrder?
    let outgoing: Bool?
    let authored: Bool?
    let inProviderInbox: Bool?
    public let subject: String?

    var needsHTMLText: Bool {
        if case .html = body { bodyText == nil } else { false }
    }

    var readableText: String {
        switch body {
        case .plain(let text): text
        case .html(let markup): bodyText ?? ReaderHTML.prepare(markup)?.text ?? ""
        }
    }

    var preview: String {
        String(readableText.prefix(4096).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(240))
    }

    init(
        id: Int, sender: String, address: String, timestamp: String, body: MessageBody, copies: [String] = [],
        deliveredTo: String? = nil, replyAddress: String? = nil, remoteID: String? = nil,
        providerThreadID: String? = nil, internetMessageID: String? = nil, referenceIDs: [String]? = nil,
        inlineImages: [String: Data]? = nil, bodyText: String? = nil, order: MailOrder? = nil, outgoing: Bool? = nil,
        authored: Bool? = nil, inProviderInbox: Bool? = nil, subject: String? = nil
    ) {
        self.id = id
        self.sender = sender
        self.address = address
        self.timestamp = timestamp
        self.body = body
        self.inlineImages = inlineImages
        self.bodyText = bodyText
        self.deliveredTo = deliveredTo
        self.copies = copies
        self.replyAddress = replyAddress
        self.remoteID = remoteID
        self.providerThreadID = providerThreadID
        self.internetMessageID = internetMessageID
        self.referenceIDs = referenceIDs
        self.order = order
        self.outgoing = outgoing
        self.authored = authored
        self.inProviderInbox = inProviderInbox
        self.subject = subject
    }
}

public struct MailThread: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let subject: String
    public let preview: String
    public let unread: Bool
    public let messages: [MailMessage]
    public let latest: MailMessage
    let unreadMessages: Set<Int>?

    private enum CodingKeys: CodingKey {
        case id, subject, preview, unread, messages, unreadMessages
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        subject = try values.decode(String.self, forKey: .subject)
        unread = try values.decode(Bool.self, forKey: .unread)
        messages = try values.decode([MailMessage].self, forKey: .messages)
        unreadMessages = try values.decodeIfPresent(Set<Int>.self, forKey: .unreadMessages)
        guard let last = messages.last else {
            throw DecodingError.dataCorruptedError(forKey: .messages, in: values, debugDescription: "Empty thread")
        }
        latest = last
        if last.needsHTMLText, last.remoteID != nil {
            preview = last.preview
        } else {
            preview = try values.decode(String.self, forKey: .preview)
        }
    }

    init(
        id: Int, subject: String, preview: String, unread: Bool, earlier: [MailMessage] = [], latest: MailMessage,
        unreadMessages: Set<Int>? = nil
    ) {
        self.id = id
        self.subject = subject
        self.preview = preview
        self.unread = unread
        self.messages = earlier + [latest]
        self.latest = latest
        self.unreadMessages = unreadMessages
    }
}

public struct Inbox: Sendable {
    public let threads: [MailThread]
    public private(set) var selectedIndex: Int?

    public init(threads: [MailThread]) {
        self.threads = threads
        selectedIndex = threads.indices.first
    }

    public var selected: MailThread? {
        selectedIndex.map { threads[$0] }
    }

    public mutating func select(id: Int) {
        if let index = threads.firstIndex(where: { $0.id == id }) {
            selectedIndex = index
        }
    }

    public mutating func move(by offset: Int) {
        guard let index = selectedIndex else { return }
        let clampedOffset = min(max(offset, -index), threads.count - 1 - index)
        selectedIndex = index + clampedOffset
    }
}
