import Foundation
import MailApp
import MailCore

actor PreviewMailbox: MailProviderClient {
    private struct Delivery: Codable, Sendable {
        let token: String
        let date: Date
    }

    let identity: MailIdentity
    private let file: URL
    private var deliveries: [Delivery]

    init(_ provider: MailProvider, root: URL) throws {
        let address = provider == .gmail ? "work@example.org" : "personal@example.org"
        identity = MailIdentity(provider: provider, address: address)
        file = root.appending(path: provider.rawValue + ".json")
        if FileManager.default.fileExists(atPath: file.path) {
            deliveries = try JSONDecoder().decode([Delivery].self, from: Data(contentsOf: file))
        } else {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            deliveries = [Delivery(token: UUID().uuidString, date: .now)]
            try JSONEncoder().encode(deliveries).write(to: file, options: .atomic)
        }
    }

    @discardableResult
    func deliver() throws -> String {
        let delivery = Delivery(token: UUID().uuidString, date: .now)
        let updated = [delivery] + deliveries.prefix(24)
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        deliveries = Array(updated)
        return delivery.token
    }

    func inbox(limit: Int) -> [RemoteMessage] {
        let messages = deliveries.prefix((limit + 1) / 2).flatMap { delivery in
            let pair = [
                SyntheticMail.newsletter(for: identity.address, token: delivery.token),
                SyntheticMail.receipt(for: identity.address, token: delivery.token),
            ]
            return pair.map { RemoteMessage(id: $0.id, raw: $0.raw, unread: true, date: delivery.date) }
        }
        return Array(messages.prefix(limit))
    }

    func submit(_: OutgoingMail) throws { throw ProviderError.refused }
}

struct PreviewMail {
    let work: PreviewMailbox
    let personal: PreviewMailbox

    init(root: URL) throws {
        work = try PreviewMailbox(.gmail, root: root)
        personal = try PreviewMailbox(.iCloud, root: root)
    }

    func mailbox(_ provider: MailProvider) -> PreviewMailbox { provider == .gmail ? work : personal }

    var accounts: [PreviewAccount] {
        [work, personal].map { PreviewAccount(identity: $0.identity, client: $0) }
    }
}
