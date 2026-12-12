import Foundation
import MailCore

extension Workspace {
    func restore(_ session: SpaceSession) throws {
        guard let database else { throw MailStoreError.database }
        let space = session.mail.space
        let pending = try database.pending(in: space)
        let queued = Set(pending.map(\.id))
        for editor in library.editors where editor.draft.space == space {
            if try queued.contains(editor.id) || database.hasReceipt(for: editor.draft) {
                library.remove(editor)
            }
        }
        for draft in try database.recovered(in: space) {
            if try queued.contains(draft.id) || database.hasReceipt(for: draft) {
                try database.acknowledge(draft)
                continue
            }
            if library.restore(draft) {
                storageWarning = "Two versions of a draft were recovered. Both are in Drafts."
            }
            if library.warning == nil { try database.acknowledge(draft) }
        }
        session.outbox = pending
        session.reminders = try database.reminders(in: space)
        session.mail.applyReminders(session.reminders)
        try reloadMail(session)
    }

    func reloadMail(_ session: SpaceSession) throws {
        guard let database else { throw MailStoreError.database }
        let space = session.mail.space
        session.mail.apply(try database.placements(in: space), rules: try database.rules(in: space))
    }

    func persistFiling(_ updated: AccountMail, thread: Int) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.file(thread, in: space, destination: updated.location(thread))
            session.mail = updated
        } catch {
            clearNotice()
            session.notice = MailNotice("Couldn’t change folders. Try again.", isError: true)
        }
    }

    func updateRule(_ rule: SenderRule, enabled: Bool) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.update(rule, in: space, enabled: enabled)
            try reloadMail(session)
            clearNotice()
        } catch {
            session.notice = MailNotice("Couldn’t update sender settings.", isError: true)
        }
    }

    func queue(due: Date, settle: Bool, immediate: Bool = false, message: String) {
        guard let editor, editor.ready else { return }
        let draft = editor.draft
        do {
            guard let database else { throw MailStoreError.database }
            let item = try database.enqueue(draft, due: due, settle: settle, immediate: immediate)
            session.outbox.append(item)
            session.outbox.sort { $0.due < $1.due }
            finishDraft(MailNotice(message, undoFiling: settle, delivery: item.id))
            if settle {
                session.mail.file(in: .settled)
                if inbox.selected == nil { session.zen = false }
            }
        } catch {
            session.notice = MailNotice("Couldn’t queue this message. Your draft is still here.", isError: true)
            library.save()
        }
    }

    func process(now: Date) {
        for account in [work, personal] {
            account.expireNotice(at: now)
            do {
                guard let database else { throw MailStoreError.database }
                try processReminders(account, now: now)
                guard account.outbox.contains(where: { $0.state == .queued && $0.due <= now }) else { continue }
                try database.runDue(in: account.mail.space, now: now)
                let pending = try database.pending(in: account.mail.space)
                let failures = Set(pending.filter { $0.state == .failed }.map(\.id))
                let failed = account.outbox.contains { $0.state == .queued && failures.contains($0.id) }
                replaceOutbox(pending, for: account)
                if failed {
                    try reloadMail(account)
                    account.notice = MailNotice("Couldn’t send a message. Check the Outbox.", isError: true)
                } else if let notice = account.notice, let id = notice.delivery,
                    !account.outbox.contains(where: { $0.id == id })
                {
                    account.notice = MailNotice("Sent · Simulation", undoFiling: notice.undoFiling, now: now)
                }
            } catch {
                account.notice = MailNotice("Can’t check delivery. Check the Outbox.", isError: true)
            }
        }
    }

    private func replaceOutbox(_ pending: [Delivery], for account: SpaceSession) {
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
        do {
            guard let database else { throw MailStoreError.database }
            let draft = try database.recall(item, in: space)
            session.outbox.removeAll { $0.id == item.id }
            let editor = library.start(draft)
            if library.warning == nil { try database.acknowledge(draft) }
            try reloadMail(session)
            run(.resume(editor.id))
        } catch {
            session.notice = MailNotice("Couldn’t undo send. Check the Outbox.", isError: true)
        }
    }

    func retry(_ item: Delivery) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.retry(item, in: space)
            session.outbox = try database.pending(in: space)
            clearNotice()
            session.notice = MailNotice("Sent · Simulation")
        } catch {
            session.notice = MailNotice("Couldn’t confirm delivery. Check the Outbox.", isError: true)
        }
    }
}
