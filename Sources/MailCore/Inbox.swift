public enum MessageBody: Equatable, Codable, Sendable {
    case plain(String)
    case html(String)
}

public struct MailMessage: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let sender: String
    public let address: String
    public let timestamp: String
    public let body: MessageBody
    public let deliveredTo: String?
    public let copies: [String]
    public let replyAddress: String?
    public let remoteID: String?
    public let providerThreadID: String?
    public let internetMessageID: String?
    public let referenceIDs: [String]?

    init(
        id: Int, sender: String, address: String, timestamp: String, body: MessageBody, copies: [String] = [],
        deliveredTo: String? = nil, replyAddress: String? = nil, remoteID: String? = nil,
        providerThreadID: String? = nil, internetMessageID: String? = nil, referenceIDs: [String]? = nil
    ) {
        self.id = id
        self.sender = sender
        self.address = address
        self.timestamp = timestamp
        self.body = body
        self.deliveredTo = deliveredTo
        self.copies = copies
        self.replyAddress = replyAddress
        self.remoteID = remoteID
        self.providerThreadID = providerThreadID
        self.internetMessageID = internetMessageID
        self.referenceIDs = referenceIDs
    }
}

public struct MailThread: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let subject: String
    public let preview: String
    public let unread: Bool
    public let messages: [MailMessage]
    public let latest: MailMessage

    init(id: Int, subject: String, preview: String, unread: Bool, earlier: [MailMessage] = [], latest: MailMessage) {
        self.id = id
        self.subject = subject
        self.preview = preview
        self.unread = unread
        self.messages = earlier + [latest]
        self.latest = latest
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
