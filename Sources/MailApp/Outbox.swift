import Foundation
import MailCore

extension Workspace {
    func reloadMail(_ session: SpaceSession) throws {
        guard let database else { throw MailStoreError.database }
        try session.mail.restoreFiling(from: database, for: connection?.identity)
    }

    func persistFiling(_ updated: AccountMail, thread: Int) {
        do {
            guard let database else { throw MailStoreError.database }
            try updated.saveLocation(thread: thread, to: database, replacing: session.mail)
            session.replaceMail(with: updated, moving: thread)
        } catch {
            clearNotice()
            session.notice = .failedAttempt("Couldn’t save this change. Try again.")
        }
    }

    func updateRule(_ rule: SenderRule, enabled: Bool) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.update(rule, in: space, enabled: enabled)
            try reloadMail(session)
            clearNotice()
        } catch {
            session.notice = .failedAttempt("Couldn’t update sender settings.")
        }
    }

    func queue(due: Date, settle: Bool, immediate: Bool = false, message: String) {
        guard canSendDraft, connection?.disconnected != true, let editor, editor.ready else { return }
        var draft = editor.draft
        if connection?.identity.provider == .iCloud { draft.from = draft.from ?? defaultSender }
        do {
            guard let database else { throw MailStoreError.database }
            let item = try database.enqueue(
                draft, due: due, settle: settle, immediate: immediate,
                conversation: draft.threadID.flatMap { session.mail.thread($0) })
            session.outbox.append(item)
            session.outbox.sort { $0.due < $1.due }
            finishDraft(MailNotice(message, undoFiling: settle, delivery: item.id))
            if settle, let thread = draft.threadID {
                var settled = session.mail
                settled.file(in: .settled, owner: item.id)
                session.replaceMail(with: settled, moving: thread)
                if inbox.selected == nil { session.zen = false }
            }
        } catch {
            session.notice = .failedAttempt("Couldn’t queue this message. Your draft is still here.")
            library.save()
        }
    }

    func process(now: Date) {
        if connection != nil { checkConnection(now: now) }
        for account in [work, personal] {
            account.expireNotice(at: now)
            do {
                guard let database else { throw MailStoreError.database }
                try processReminders(account, now: now)
                guard connection == nil, account.outbox.contains(where: { $0.state == .queued && $0.due <= now }) else {
                    continue
                }
                try database.runDue(in: account.mail.space, now: now)
                let pending = try database.pending(in: account.mail.space)
                let failures = Set(pending.filter { $0.state == .failed }.map(\.id))
                let failed = account.outbox.contains { $0.state == .queued && failures.contains($0.id) }
                replaceOutbox(pending, for: account)
                if failed {
                    try reloadMail(account)
                    account.notice = .failedAttempt("Couldn’t send a message. Check the Outbox.")
                } else if let notice = account.notice, let id = notice.delivery,
                    !account.outbox.contains(where: { $0.id == id })
                {
                    account.notice = .sent(simulated: true, undoFiling: notice.undoFiling, now: now)
                }
            } catch {
                let failure = "Can’t check delivery. Check the Outbox."
                if account.notice?.text != failure { account.notice = MailNotice(failure, isError: true) }
            }
        }
    }

    func replaceOutbox(_ pending: [Delivery], for account: SpaceSession) {
        let choices = account === session && palette ? results : []
        account.outbox = pending
        guard choices.indices.contains(highlight) else { return }
        let selected = choices[highlight]
        if let index = results.firstIndex(of: selected) {
            highlight = index
        } else if step == .undoSend || selected == .undoSend {
            togglePalette()
        }
    }

    func recall(_ item: Delivery) {
        guard session.submitting != item.id else { return }
        do {
            guard let database else { throw MailStoreError.database }
            let draft = try database.recall(item, in: space)
            session.outbox.removeAll { $0.id == item.id }
            let editor = library.start(draft)
            if library.warning == nil { try database.acknowledge(draft) }
            try reloadMail(session)
            run(.resume(editor.id))
        } catch {
            session.notice = .failedAttempt("Couldn’t undo send. Check the Outbox.")
        }
    }

    func retry(_ item: Delivery) {
        if connection != nil {
            if item.state == .failed { submit(item) }
            return
        }
        do {
            guard let database else { throw MailStoreError.database }
            try database.retry(item, in: space)
            session.outbox = try database.pending(in: space)
            clearNotice()
            session.notice = .sent(simulated: true)
        } catch {
            session.notice = .failedAttempt("Couldn’t confirm delivery. Check the Outbox.")
        }
    }
}
