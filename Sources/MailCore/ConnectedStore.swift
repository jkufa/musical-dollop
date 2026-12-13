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
        guard messages != lastPage else { return nil }
        let fresh = WireMail.threads(messages, account: identity.address)
        guard messages.isEmpty || !fresh.isEmpty else { throw ProviderError.malformed }
        let previous = try cached()
        let database = try MailDatabase(url: databaseURL)
        let placements = try reconcile(fresh, previous: previous, alias: alias, in: database)
        let pending = try database.pending(in: identity.space)
        var keep = references.union(placements.filter { $0.destination != .inbox }.map(\.thread))
        keep.formUnion(try database.reminders(in: identity.space).map(\.thread))
        keep.formUnion(pending.compactMap(\.sourceThread))
        let freshIDs = Set(fresh.map(\.id))
        let retained = previous.filter { keep.contains($0.id) && !freshIDs.contains($0.id) }
        let threads = fresh + retained
        guard freshIDs.count == fresh.count else { throw ProviderError.malformed }
        let snapshot = Snapshot(identity: identity, threads: threads)
        try Task.checkCancellation()
        try JSONEncoder().encode(snapshot).write(to: cacheURL, options: .atomic)
        lastPage = messages
        return AccountMail(space: identity.space, threads: threads, samplesAllowed: false)
    }

    private func reconcile(_ fresh: [MailThread], previous: [MailThread], alias: String?, in database: MailDatabase)
        throws
        -> [Placement]
    {
        let prior = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let arrivals = Set(
            fresh.compactMap { thread -> Int? in
                guard let earlier = prior[thread.id] else { return nil }
                let known = Set(earlier.messages.compactMap(\.remoteID))
                return thread.messages.contains { message in
                    guard let remote = message.remoteID else { return false }
                    return !known.contains(remote) && !identity.permits(message.address, alias: alias)
                } ? thread.id : nil
            })
        return try database.reopenSettled(arrivals, in: identity.space)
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

extension MailDatabase {
    fileprivate func reopenSettled(_ arrivals: Set<Int>, in space: MailSpace) throws -> [Placement] {
        try transaction {
            let existing = try placements(in: space)
            for item in existing where item.destination == .settled && arrivals.contains(item.thread) {
                try file(item.thread, in: space, destination: .inbox)
            }
            return existing
        }
    }
}
