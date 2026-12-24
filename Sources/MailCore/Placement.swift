import Foundation

public struct Placement: Codable, Equatable, Sendable {
    public let thread: Int
    public let destination: Mailbox
    let owner: UUID?
    var finished: Set<Int>?
    var legacyCategory: String?
    var snapshot: FilingSnapshot?

    var category: String? {
        switch destination {
        case .projects: "Projects"
        case .receipts: "Shopping"
        default: legacyCategory
        }
    }

    func moved(
        to folder: Mailbox, owner: UUID? = nil, finished: Set<Int>? = nil, conversation: MailThread? = nil
    ) -> Placement {
        var updated = Placement(thread: thread, destination: folder, owner: owner)
        updated.finished = finished.map { (self.finished ?? []).union($0) } ?? self.finished
        updated.legacyCategory = category
        if folder != .inbox, let conversation {
            updated.finished = (updated.finished ?? []).union(conversation.messages.map(\.id))
            updated.snapshot = FilingSnapshot(conversation)
        }
        return updated
    }
}

public struct SenderRule: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case block, unsubscribe
    }
    public var id: String { address }
    public let address: String
    public let kind: Kind

    public init(address: String, kind: Kind) {
        self.address = address.lowercased()
        self.kind = kind
    }
}

extension MailDatabase {
    public func placements(in space: MailSpace) throws -> [Placement] {
        try recordKeys(in: space, category: "location").compactMap { key in
            guard let id = Int(key), key == String(id) else { return nil }
            do { return try placement(id, in: space) } catch is DecodingError { return nil } catch MailStoreError
                .malformed
            { return nil }
        }
    }

    func placement(_ thread: Int, in space: MailSpace) throws -> Placement? {
        let record = try records(Placement.self, in: space, category: "location", key: String(thread)).first
        if let record, record.thread != thread || !space.destinations.contains(record.destination) {
            throw MailStoreError.malformed
        }
        return record
    }

    func save(_ placement: Placement, in space: MailSpace) throws {
        try put(placement, in: space, category: "location", key: String(placement.thread))
    }

    public func file(
        _ thread: Int, in space: MailSpace, destination: Mailbox, owner: UUID? = nil, conversation: MailThread? = nil
    ) throws {
        guard space.destinations.contains(destination), conversation == nil || conversation?.id == thread
        else { throw MailStoreError.invalidChange }
        let previous = try placement(thread, in: space) ?? Placement(thread: thread, destination: .inbox, owner: nil)
        try save(previous.moved(to: destination, owner: owner, conversation: conversation), in: space)
    }

    public func rules(in space: MailSpace) throws -> [SenderRule] {
        try records(SenderRule.self, in: space, category: "sender")
    }

    public func update(_ rule: SenderRule, in space: MailSpace, enabled: Bool) throws {
        if enabled {
            try put(rule, in: space, category: "sender", key: rule.id)
        } else {
            try remove(in: space, category: "sender", key: rule.id)
        }
    }
}
