import MailCore

extension Workspace {
    var sheetPresented: Bool { guidePresented || settingsSheetOpen || accounts?.presented == true }
    var settingsSheetOpen: Bool { focusSheetOpen || session.ruleDraft != nil }

    var mailSections: [Mailbox] { [.inbox, .allMail, .drafts, .outbox, .reminders] }
    var mailFilters: [Mailbox] { [.unread, .conversations, .newsletters, .settled] }

    var sectionTitle: String {
        if mailbox == .category, let name = session.mail.selectedCategory { return name }
        return mailbox.displayName
    }

    var sectionCommands: [MailCommand] {
        mailSections.map(MailCommand.section) + categoryNames.map(MailCommand.category)
    }

    func cycleSection(by offset: Int) {
        let sections = sectionCommands
        let current: MailCommand = mailbox == .category ? .category(sectionTitle) : .section(mailbox)
        let index = sections.firstIndex(of: current) ?? (offset > 0 ? -1 : 0)
        run(sections[(index + offset + sections.count) % sections.count])
    }

    var targetAllowsFocus: Bool {
        guard let thread = inbox.selected else { return false }
        return session.mail.canChangeFocus(thread: thread.id, message: session.mail.focusRow(for: thread).message)
    }

    var focusActionTitle: String {
        guard let thread = inbox.selected else { return MailCommand.toggleFocus.label }
        return session.mail.focusRow(for: thread).inFocus ? "Remove from Focus" : "Add to Focus"
    }

    func toggleFocus() {
        guard let thread = inbox.selected else { return }
        correctFocus(thread: thread.id, message: session.mail.focusRow(for: thread).message.id)
    }

    func correctFocus(thread: Int, message: Int) {
        guard editor == nil, !sheetPresented, !mailbox.isCollection,
            let conversation = session.mail.thread(thread),
            let index = conversation.messages.firstIndex(where: { $0.id == message }),
            session.mail.canChangeFocus(thread: thread, message: conversation.messages[index])
        else { return }
        var updated = session.mail
        let include = !updated.isInFocus(thread: thread, message: message)
        updated.correctFocus(thread: thread, message: message, include: include)
        let text: String
        if include {
            text = "Added to Focus"
        } else if let remaining = conversation.messages.lastIndex(where: { item in
            updated.isInFocus(thread: thread, message: item.id)
        }) {
            let other = remaining < index ? "An earlier message" : "Another message"
            text = "Removed from Focus. " + other + " keeps this conversation in Focus."
        } else {
            text = "Removed from Focus"
        }
        let offer = ruleOffer(MailTarget(thread: thread, message: message), include: include)
        persistFocus(updated, thread: thread, notice: MailNotice(text, undoFiling: true, rule: offer))
    }

    func categorize(thread: Int, as name: String?) {
        guard editor == nil, !sheetPresented, !mailbox.isCollection, let conversation = session.mail.thread(thread),
            name.map(categoryNames.contains) ?? true
        else { return }
        var updated = session.mail
        updated.discardFocusUndo()
        updated.categorize(thread: thread, as: name)
        guard updated.canUndoFocus else { return }
        let text = name.map { "Category changed to " + $0 } ?? "Category removed"
        let message = session.mail.focusRow(for: conversation).message
        let offer = ruleOffer(MailTarget(thread: thread, message: message.id), category: name)
        persistFocus(updated, thread: thread, notice: MailNotice(text, undoFiling: true, rule: offer))
    }

    func undoMailChange() {
        session.cancelSearch()
        defer { if let thread = inbox.selected { session.readingPlaces.returning(to: thread.id) } }
        if session.mail.canUndoRule {
            do {
                try undoRule()
            } catch {
                session.notice = .failedAttempt("Couldn’t undo this rule. Try again.")
            }
            return
        }
        var updated = session.mail
        if updated.canUndoFocus {
            guard let thread = updated.undoFocus() else { return }
            persistFocus(updated, thread: thread, notice: nil)
        } else if let thread = updated.lastFiled {
            updated.undo()
            clearNotice()
            persistFiling(updated, thread: thread)
        }
    }

    private func persistFocus(_ updated: AccountMail, thread: Int, notice: MailNotice?) {
        do {
            guard let database else { throw MailStoreError.database }
            var updated = updated
            try updated.saveFocus(thread: thread, to: database)
            session.replaceMail(with: updated, moving: thread)
            session.notice = notice
            if inbox.selected == nil { session.zen = false }
        } catch {
            session.notice = .failedAttempt("Couldn’t save this change. Try again.")
        }
    }
}
