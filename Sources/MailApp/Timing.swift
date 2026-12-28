import Foundation
import MailCore

extension Workspace {
    func updateReminder(_ reminder: Reminder, cancel: Bool = false) {
        do {
            guard let database else { throw MailStoreError.database }
            if cancel {
                try database.cancel(reminder, in: space)
            } else {
                try database.save(reminder, in: space)
            }
            session.reminders = try database.reminders(in: space)
            var updated = session.mail
            updated.applyReminders(session.reminders)
            session.replaceMail(with: updated, moving: reminder.thread)
            clearNotice()
            if inbox.selected == nil { session.zen = false }
            if !cancel {
                let label = reminder.kind == .snooze ? "Snoozed until " : "Follow up "
                session.notice = MailNotice(label + reminder.due.mailTime)
            }
        } catch {
            session.notice = MailNotice("Couldn’t update reminders.", isError: true)
        }
    }

    func openReminder(_ reminder: Reminder) {
        var updated = session.mail
        updated.reveal(reminder.thread)
        guard updated.inbox.selected?.id == reminder.thread else {
            session.notice = MailNotice("This conversation is hidden. Check snoozes and hidden senders.", isError: true)
            return
        }
        session.cancelSearch()
        session.editor = nil
        session.collection = nil
        session.mail = updated
        updateReminder(reminder, cancel: true)
    }

    func processReminders(_ account: SpaceSession, now: Date) throws {
        guard account.reminders.contains(where: { !$0.ready && $0.due <= now }), let database else { return }
        let reminders = try database.wake(in: account.mail.space, now: now)
        try account.mail.restoreRules(from: database)
        account.reminders = reminders
        account.mail.applyReminders(account.reminders)
    }

    func reschedule(_ item: Delivery, to date: Date) {
        guard session.submitting != item.id else { return }
        do {
            guard let database else { throw MailStoreError.database }
            try database.reschedule(item, in: space, to: date)
            session.outbox = try database.pending(in: space)
            if item.settledThread != nil { try reloadMail(session) }
            clearNotice()
            session.notice = MailNotice("Queued on this Mac · " + date.mailTime + simulationSuffix, delivery: item.id)
        } catch {
            session.notice = MailNotice("Couldn’t change the time. Check the Outbox.", isError: true)
        }
    }
}

extension Date {
    var mailTime: String { formatted(.dateTime.month().day().hour().minute().timeZone()) }
}
