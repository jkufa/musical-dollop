import Foundation

public struct MailIdentity: Codable, Sendable, Equatable {
    public let provider: MailProvider
    public let address: String

    public init(provider: MailProvider, address: String) {
        self.provider = provider
        self.address = address
    }

    public var space: MailSpace { provider.space }

    public func normalizedAlias(_ input: String) throws -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty || value == address.lowercased() { return nil }
        guard provider == .iCloud, WireAddress.valid(value) else { throw ProviderError.invalidAddress }
        return value
    }

    public func permits(_ sender: String, alias: String?) -> Bool {
        guard WireAddress.valid(sender) else { return false }
        return sender.lowercased() == address.lowercased()
            || (provider == .iCloud && sender.lowercased() == alias?.lowercased())
    }
}

public actor ConnectedStore {
    public let identity: MailIdentity
    private let client: any MailProviderClient
    private let folder: URL
    private var lastPage: [RemoteMessage]?
    private var lastAlias: String?
    private var cacheURL: URL { folder.appending(path: "inbox.json") }
    private var databaseURL: URL { folder.appending(path: "mail.sqlite") }

    public init(identity: MailIdentity, client: any MailProviderClient, folder: URL) {
        self.identity = identity
        self.client = client
        self.folder = folder
    }

    private struct Snapshot: Codable {
        let identity: MailIdentity
        let threads: [MailThread]
    }

    public func cached() throws -> [MailThread] {
        guard FileManager.default.fileExists(atPath: cacheURL.path) else { return [] }
        let data = try Data(contentsOf: cacheURL)
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
            snapshot.identity == identity
        else { return [] }
        return snapshot.threads
    }

    public func refresh(keeping references: Set<Int>, alias: String? = nil) async throws -> AccountMail? {
        let messages = try await client.inbox(limit: 50)
        try Task.checkCancellation()
        let previous = try cached()
        let database = try MailDatabase(url: databaseURL)
        let filing = try database.reconcileFiling(with: previous, in: identity.space)
        if messages == lastPage, alias == lastAlias, !previous.isEmpty {
            guard filing.changed else { return nil }
            return AccountMail(space: identity.space, threads: previous, samplesAllowed: false)
        }
        let fresh = WireMail.threads(messages, account: identity.address, alias: alias)
        guard messages.isEmpty || !fresh.isEmpty else { throw ProviderError.malformed }
        let pending = try database.pending(in: identity.space)
        let tracked = filing.placements.filter { $0.destination != .inbox || $0.snapshot != nil }
        let choices = try database.focusThreadIDs(in: identity.space).union(tracked.map(\.thread))
        var keep = references.union(choices)
        keep.formUnion(try database.reminders(in: identity.space).map(\.thread))
        keep.formUnion(pending.compactMap(\.sourceThread))
        let freshIDs = Set(fresh.map(\.id))
        let retained = previous.filter { keep.contains($0.id) && !freshIDs.contains($0.id) }
        let threads = fresh.keepingEarlierMessages(from: previous, for: choices) + retained
        guard freshIDs.count == fresh.count else { throw ProviderError.malformed }
        let snapshot = Snapshot(identity: identity, threads: threads)
        try Task.checkCancellation()
        try database.applyRules(to: threads, after: previous, for: identity)
        try JSONEncoder().encode(snapshot).write(to: cacheURL, options: .atomic)
        try database.recordArrivals(fresh, for: identity)
        _ = try database.reconcileFiling(with: threads, in: identity.space)
        lastPage = messages
        lastAlias = alias
        return AccountMail(space: identity.space, threads: threads, samplesAllowed: false)
    }

    public func submit(_ item: Delivery, replyingTo thread: MailThread?, alias: String? = nil) async throws {
        let database = try MailDatabase(url: databaseURL)
        let draft = try database.claim(item, in: identity.space)
        let mail: OutgoingMail
        do {
            guard draft.threadID == thread?.id else { throw ProviderError.malformed }
            let sender = draft.from ?? identity.address
            guard identity.permits(sender, alias: alias) else { throw ProviderError.invalidAddress }
            mail = try WireMail.outgoing(draft, from: sender, replyingTo: thread, provider: identity.provider)
        } catch {
            try database.finishSubmission(item, in: identity.space, accepted: false)
            throw ProviderError.invalidAddress
        }
        do {
            try await client.submit(mail, alias: alias)
        } catch let issue as GmailError {
            try database.finishSubmission(item, in: identity.space, accepted: false)
            throw issue
        } catch let error as ProviderError
            where [.authentication, .refused, .invalidAddress, .configuration, .offline].contains(error)
        {
            try database.finishSubmission(item, in: identity.space, accepted: false)
            throw error
        } catch {
            throw ProviderError.uncertain
        }
        do {
            try database.finishSubmission(item, in: identity.space, accepted: true)
        } catch {
            throw ProviderError.uncertain
        }
    }
}
