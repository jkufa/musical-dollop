import Foundation

public struct Placement: Codable, Sendable {
    public let thread: Int
    public let destination: Mailbox
    let owner: UUID?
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
        try records(Placement.self, in: space, category: "location")
    }

    public func file(_ thread: Int, in space: MailSpace, destination: Mailbox, owner: UUID? = nil) throws {
        guard space.destinations.contains(destination) else { throw MailStoreError.invalidChange }
        let placement = Placement(thread: thread, destination: destination, owner: owner)
        try put(placement, in: space, category: "location", key: String(thread))
    }

    func restoreLocation(_ item: Delivery, in space: MailSpace) throws {
        guard let thread = item.settledThread,
            try placements(in: space).first(where: { $0.thread == thread })?.owner == item.id
        else { return }
        try file(thread, in: space, destination: .inbox)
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
