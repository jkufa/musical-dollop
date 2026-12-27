import Foundation
import MailCore

@Observable
final class ConnectedMailbox {
    let identity: MailIdentity
    let store: ConnectedStore
    var alias: String?
    var pendingMail: AccountMail?
    var pendingConsent: Date?
    var pendingBaseline: AccountMail?
    var refreshing = false
    var nextCheck = Date.distantPast
    var lastChecked: Date?
    var problem: String?
    var sending: UUID?
    private let allowsSending: Bool
    private var sendingRequested = false
    var sendingEnabled: Bool {
        get { sendingRequested }
        set { sendingRequested = allowsSending && newValue }
    }
    var disconnected = false
    @ObservationIgnored var refreshTask: Task<Void, Never>?
    @ObservationIgnored var deliveryTask: Task<Void, Never>?

    init(identity: MailIdentity, store: ConnectedStore, allowsSending: Bool = true) {
        self.allowsSending = allowsSending
        self.identity = identity
        self.store = store
    }

    @concurrent
    static func prepare(
        _ identity: MailIdentity, store: ConnectedStore, folder: URL, connect: Bool, alias: String? = nil
    ) async throws -> sending PreparedWorkspace {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let database = try MailDatabase(url: folder.appending(path: "mail.sqlite"))
        let file = DraftFile(url: folder.appending(path: "drafts.json"))
        let cached = try await store.cached()
        let mail = AccountMail(space: identity.space, threads: cached, samplesAllowed: false)
        let prepared = workspace(mail, for: identity, file: file, database: database)
        guard connect else { return prepared }
        let pinned = Set(prepared.drafts.saved.compactMap(\.threadID))
        guard let updated = try await store.refresh(keeping: pinned, alias: alias) else { return prepared }
        return workspace(updated, for: identity, file: file, database: database)
    }

    nonisolated private static func workspace(
        _ mail: AccountMail, for identity: MailIdentity, file: DraftFile, database: MailDatabase
    ) -> PreparedWorkspace {
        func account(_ space: MailSpace) -> AccountMail {
            space == mail.space ? mail : AccountMail(space: space, threads: [], samplesAllowed: false)
        }
        var prepared = PreparedWorkspace(
            work: account(.work), personal: account(.personal), file: file, database: database)
        let current: WritableKeyPath<PreparedWorkspace, PreparedSpace> = mail.space == .work ? \.work : \.personal
        do {
            try prepared[keyPath: current].mail.restoreFiling(from: database, for: identity)
        } catch {
            prepared.warning = prepared.warning ?? "Couldn’t load local filing and delivery settings."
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
        prepareDraft(Draft(space: space, replyingTo: thread, all: all), parent: thread?.latest)
    }

    func newDraft(replyingTo thread: MailThread, message: MailMessage, all: Bool) -> Draft? {
        guard let draft = Draft(space: space, replyingTo: thread, messageID: message.id, all: all) else { return nil }
        return prepareDraft(draft, parent: message)
    }

    func replyRecipient(for message: MailMessage) -> String {
        let recipient = message.replyAddress ?? message.address
        return isSender(recipient) ? "" : recipient
    }

    func canReplyAll(to message: MailMessage) -> Bool {
        !replyRecipient(for: message).isEmpty && message.copies.contains { !isSender($0) }
    }

    private func isSender(_ address: String) -> Bool {
        senderChoices.contains { $0.caseInsensitiveCompare(address) == .orderedSame }
    }

    private func prepareDraft(_ original: Draft, parent: MailMessage?) -> Draft {
        var draft = original
        draft.from = connection?.alias
        if isSender(draft.recipient) { draft.recipient = "" }
        if let parent, !draft.copies.isEmpty {
            draft.copies = parent.copies.filter { !isSender($0) }.joined(separator: ", ")
        }
        return draft
    }

    var sendingAllowed: Bool { connection?.sendingEnabled ?? true }
    var simulationSuffix: String { connection == nil ? " · Simulation" : "" }

    func refreshMail() {
        guard let connection, !connection.refreshing, !connection.disconnected else { return }
        connection.refreshing = true
        let consent = jevSettings?.enabledSince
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
                privacy.received(updated?.cachedThreads ?? receivedThreads)
                guard let mail = updated else { return }
                if connection.pendingConsent != consent { connection.pendingBaseline = connection.pendingMail }
                connection.pendingMail = mail
                connection.pendingConsent = consent
                applyPendingMail(connection)
            } catch {
                connection.problem = AccountCenter.describe(error)
            }
        }
    }

    private func applyPendingMail(_ connection: ConnectedMailbox) {
        if let mail = connection.pendingMail, !palette && editor == nil && session.searchTask == nil {
            do {
                guard let database else { throw MailStoreError.database }
                let previous = session.mail
                var updated = previous
                updated.updateInbox(from: mail)
                try updated.restoreFiling(from: database, for: connection.identity)
                try updated.restoreRules(from: database)
                dropStaleUndo(after: updated)
                session.mail = updated
                connection.pendingMail = nil
                connection.problem = nil
                let baseline = connection.pendingBaseline ?? previous
                jev?.refreshed(self, previous: baseline, consent: connection.pendingConsent)
                connection.pendingBaseline = nil
                connection.pendingConsent = nil
            } catch {
                connection.problem = "Couldn’t update mail."
            }
        }
    }

    private func dropStaleUndo(after updated: AccountMail) {
        guard let notice = session.notice, notice.undoFiling, !updated.canUndoFocus,
            updated.lastFiled != session.mail.lastFiled
        else { return }
        session.notice = notice.delivery.map { MailNotice(notice.text, delivery: $0) }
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
