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
            if !library.editors.contains(where: { $0.id == draft.id }) {
                _ = library.start(draft)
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
            session.notice = "Couldn’t change folders. Try again."
        }
    }

    func updateRule(_ rule: SenderRule, enabled: Bool) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.update(rule, in: space, enabled: enabled)
            try reloadMail(session)
            clearNotice()
        } catch {
            session.notice = "Couldn’t update sender settings."
        }
    }

    func queue(due: Date, settle: Bool, immediate: Bool = false, message: String) {
        guard let draft = editor?.draft, draft.ready else { return }
        do {
            guard let database else { throw MailStoreError.database }
            let item = try database.enqueue(draft, due: due, settle: settle, immediate: immediate)
            session.outbox.append(item)
            session.outbox.sort { $0.due < $1.due }
            finishDraft(message)
            session.recent = item.id
            if settle {
                session.mail.file(in: .settled)
                session.showUndo = true
                if inbox.selected == nil { session.zen = false }
            }
        } catch {
            session.notice = "Couldn’t queue this message. Your draft is still here."
            library.save()
        }
    }

    func process(now: Date) {
        for account in [work, personal] {
            do {
                guard let database else { throw MailStoreError.database }
                try processReminders(account, now: now)
                guard account.outbox.contains(where: { $0.state == .queued && $0.due <= now }) else { continue }
                try database.runDue(in: account.mail.space, now: now)
                replaceOutbox(try database.pending(in: account.mail.space), for: account)
                if let recent = account.recent, !account.outbox.contains(where: { $0.id == recent }) {
                    account.notice = "Sent · Simulation"
                    account.recent = nil
                }
            } catch {
                account.notice = "Can’t check delivery. Check the Outbox."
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
            session.notice = "Couldn’t undo send. Check the Outbox."
        }
    }

    func retry(_ item: Delivery) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.retry(item, in: space)
            session.outbox = try database.pending(in: space)
            clearNotice()
            session.notice = "Sent · Simulation"
        } catch {
            session.notice = "Couldn’t confirm delivery. Check the Outbox."
        }
    }
}
