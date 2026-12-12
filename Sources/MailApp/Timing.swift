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
            session.mail.applyReminders(session.reminders)
            clearNotice()
            if inbox.selected == nil { session.zen = false }
            if !cancel {
                let label = reminder.kind == .snooze ? "Snoozed until " : "Follow up "
                session.notice = label + reminder.due.mailTime
            }
        } catch {
            session.notice = "Couldn’t update reminders."
        }
    }

    func openReminder(_ reminder: Reminder) {
        var updated = session.mail
        updated.reveal(reminder.thread)
        guard updated.inbox.selected?.id == reminder.thread else {
            session.notice = "This conversation is hidden. Check snoozes and hidden senders."
            return
        }
        session.editor = nil
        session.collection = nil
        session.mail = updated
        updateReminder(reminder, cancel: true)
    }

    func processReminders(_ account: SpaceSession, now: Date) throws {
        guard account.reminders.contains(where: { !$0.ready && $0.due <= now }), let database else { return }
        account.reminders = try database.wake(in: account.mail.space, now: now)
        account.mail.applyReminders(account.reminders)
    }

    func reschedule(_ item: Delivery, to date: Date) {
        do {
            guard let database else { throw MailStoreError.database }
            try database.reschedule(item, in: space, to: date)
            session.outbox = try database.pending(in: space)
            if item.settledThread != nil { try reloadMail(session) }
            clearNotice()
            session.recent = item.id
            session.notice = "Queued on this Mac · " + date.mailTime + " · Simulation"
        } catch {
            session.notice = "Couldn’t change the time. Check the Outbox."
        }
    }
}

extension Date {
    var mailTime: String { formatted(.dateTime.month().day().hour().minute().timeZone()) }
}
