import Foundation
import MailCore

@Observable
final class ConnectedMailbox {
    let identity: MailIdentity
    let store: ConnectedStore
    var alias: String?
    var pendingMail: AccountMail?
    var refreshing = false
    var nextCheck = Date.distantPast
    var lastChecked: Date?
    var problem: String?
    var sending: UUID?
    var sendingEnabled = false
    var disconnected = false
    @ObservationIgnored var refreshTask: Task<Void, Never>?
    @ObservationIgnored var deliveryTask: Task<Void, Never>?

    init(identity: MailIdentity, store: ConnectedStore) {
        self.identity = identity
        self.store = store
    }

    @concurrent
    static func prepare(_ identity: MailIdentity, store: ConnectedStore, folder: URL, connect: Bool) async throws
        -> sending PreparedWorkspace
    {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let database = try MailDatabase(url: folder.appending(path: "mail.sqlite"))
        let file = DraftFile(url: folder.appending(path: "drafts.json"))
        let cached = try await store.cached()
        let prepared = PreparedWorkspace(
            work: AccountMail(space: .work, threads: identity.space == .work ? cached : [], samplesAllowed: false),
            personal: AccountMail(
                space: .personal, threads: identity.space == .personal ? cached : [], samplesAllowed: false),
            file: file, database: database)
        if connect {
            let pinned = Set(prepared.drafts.saved.compactMap(\.threadID))
            guard let mail = try await store.refresh(keeping: pinned) else { return prepared }
            return PreparedWorkspace(
                work: identity.space == .work ? mail : prepared.work.mail,
                personal: identity.space == .personal ? mail : prepared.personal.mail,
                file: file, database: database)
        }
        return prepared
    }
}

extension Workspace {
    var sender: String { connection?.identity.address ?? space.address }
    var defaultSender: String { connection?.alias ?? sender }
    var senderChoices: [String] { [connection?.alias, sender].compactMap(\.self) }
    var canSendDraft: Bool {
        sendingAllowed && senderChoices.contains(editor?.draft.from ?? defaultSender)
    }

    func newDraft(replyingTo thread: MailThread? = nil, all: Bool = false) -> Draft {
        var draft = Draft(space: space, replyingTo: thread, all: all)
        draft.from = connection?.alias
        if let alias = connection?.alias, let message = thread?.latest {
            if draft.recipient.lowercased() == alias { draft.recipient = "" }
            if all {
                draft.copies = message.copies.filter { $0.lowercased() != alias }.joined(separator: ", ")
            }
        }
        return draft
    }

    var sendingAllowed: Bool { connection?.sendingEnabled ?? true }
    var simulationSuffix: String { connection == nil ? " · Simulation" : "" }

    func refreshMail() {
        guard let connection, !connection.refreshing, !connection.disconnected else { return }
        connection.refreshing = true
        let pinned = Set(drafts.compactMap(\.threadID))
        connection.refreshTask = Task { [weak self] in
            defer {
                connection.refreshing = false
                connection.refreshTask = nil
                connection.nextCheck = Date.now.addingTimeInterval(180)
            }
            do {
                let updated = try await connection.store.refresh(keeping: pinned, alias: connection.alias)
                guard let self, !connection.disconnected, !Task.isCancelled else { return }
                connection.lastChecked = .now
                connection.problem = nil
                guard let mail = updated else { return }
                connection.pendingMail = mail
                applyPendingMail(connection)
            } catch {
                connection.problem = AccountCenter.describe(error)
            }
        }
    }

    private func applyPendingMail(_ connection: ConnectedMailbox) {
        if let mail = connection.pendingMail, !palette && editor == nil && session.searchTask == nil {
            do {
                try reloadMail(session)
                session.mail.updateInbox(from: mail)
                connection.pendingMail = nil
                connection.problem = nil
            } catch {
                connection.problem = "Couldn’t update the inbox."
            }
        }
    }

    func checkConnection(now: Date) {
        guard let connection, !connection.disconnected else { return }
        applyPendingMail(connection)
        if connection.nextCheck <= now { refreshMail() }
        if let item = session.outbox.first(where: { $0.state == .queued && $0.due <= now }) {
            submit(item)
        }
    }

    func submit(_ item: Delivery) {
        guard let connection, !connection.disconnected, connection.sendingEnabled,
            connection.sending == nil, let database, session.outbox.contains(item)
        else { return }
        let target = session
        let thread = item.sourceThread.flatMap { target.mail.thread($0) }
        connection.sending = item.id
        target.submitting = item.id
        connection.deliveryTask = Task {
            defer {
                connection.sending = nil
                target.submitting = nil
                connection.deliveryTask = nil
            }
            var failure: String?
            do {
                try await connection.store.submit(item, replyingTo: thread, alias: connection.alias)
            } catch {
                failure = AccountCenter.describe(error, sending: true)
            }
            do {
                replaceOutbox(try database.pending(in: target.mail.space), for: target)
                if let failure {
                    if target.outbox.contains(where: { $0.id == item.id && $0.state == .queued }) {
                        connection.sendingEnabled = false
                    }
                    try reloadMail(target)
                    target.notice = MailNotice(failure, isError: true)
                } else {
                    let canUndo = target.notice?.delivery == item.id && target.notice?.undoFiling == true
                    target.notice = MailNotice("Sent", undoFiling: canUndo)
                }
            } catch {
                connection.sendingEnabled = false
                target.notice = MailNotice("Check delivery before sending again.", isError: true)
            }
        }
    }
}
