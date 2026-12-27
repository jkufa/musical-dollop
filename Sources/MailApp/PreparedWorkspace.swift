import MailCore

nonisolated struct PreparedDrafts {
    var file: DraftFile?
    var saved: [Draft] = []
    var warning: String?

    init(file: DraftFile?) {
        do {
            saved = try file?.load() ?? []
            self.file = file
        } catch {
            warning = "Couldn’t open saved drafts. Changes will stay in this session."
        }
    }

    mutating func reconcile(in database: MailDatabase, queued: [MailSpace: Set<Delivery.ID>]) throws -> Bool {
        let recovered = try MailSpace.allCases.flatMap { try database.recovered(in: $0) }
        func pending(_ draft: Draft) throws -> Bool {
            try queued[draft.space]?.contains(draft.id) != true && !database.hasReceipt(for: draft)
        }
        var drafts = try saved.filter(pending)
        var conflict = false
        for draft in recovered where try pending(draft) {
            if let index = drafts.firstIndex(where: { $0.id == draft.id }) {
                guard drafts[index] != draft else { continue }
                drafts[index] = drafts[index].duplicate()
                conflict = true
            }
            drafts.insert(draft, at: 0)
        }
        if drafts != saved {
            saved = drafts
            do {
                try file?.save(saved)
            } catch {
                warning = "Couldn’t save drafts. Keep Delight open and try again."
            }
        }
        if warning == nil {
            for draft in recovered { try database.acknowledge(draft) }
        }
        return conflict
    }
}

nonisolated struct PreparedSpace {
    var mail: AccountMail
    var outbox: [Delivery] = []
    var reminders: [Reminder] = []
    var categoryStyles: [MailCategoryStyle] = []
    var rules: [MailRule] = []
    var includedInFocusSetup: Bool?

    mutating func restore(in database: MailDatabase) throws {
        let space = mail.space
        outbox = try database.pending(in: space)
        reminders = try database.reminders(in: space)
        mail.applyReminders(reminders)
        let placements = try database.placements(in: space)
        let rules = try database.rules(in: space)
        if !placements.isEmpty || !rules.isEmpty { mail.apply(placements, rules: rules) }
    }

    mutating func restoreFocus(in database: MailDatabase) throws {
        let result = Result { try mail.restoreFocus(from: database) }
        categoryStyles = try database.categoryStyles(in: mail.space)
        let saved = try database.mailRules(in: mail.space)
        rules = saved.rules
        try mail.restoreRules(from: database)
        includedInFocusSetup = try database.focusSetupSelection(in: mail.space)
        try result.get()
        if saved.damaged { throw MailRuleError.damaged }
    }
}

nonisolated struct PreparedWorkspace {
    let database: MailDatabase?
    var work: PreparedSpace
    var personal: PreparedSpace
    var drafts: PreparedDrafts
    var warning: String?

    init(work: AccountMail, personal: AccountMail, file: DraftFile?, database: MailDatabase?) {
        self.work = PreparedSpace(mail: work)
        self.personal = PreparedSpace(mail: personal)
        self.database = database
        drafts = PreparedDrafts(file: file)
        do {
            guard let database else { throw MailStoreError.database }
            try self.work.restore(in: database)
            try self.personal.restore(in: database)
            let queued: [MailSpace: Set<Delivery.ID>] = [
                .work: Set(self.work.outbox.map(\.id)),
                .personal: Set(self.personal.outbox.map(\.id)),
            ]
            if try drafts.reconcile(in: database, queued: queued) {
                warning = "Two versions of a draft were recovered. Both are in Drafts."
            }
            do {
                try self.work.mail.restoreViewed(from: database)
                try self.personal.mail.restoreViewed(from: database)
            } catch {
                viewedLog.error("Couldn’t load opened mail. Its unread dots are back.")
            }
            do {
                let workResult = Result { try self.work.restoreFocus(in: database) }
                try self.personal.restoreFocus(in: database)
                try workResult.get()
            } catch MailRuleError.damaged {
                warning = warning ?? "Couldn’t load a saved rule. Its mail stays in Focus."
            } catch {
                warning = warning ?? "Couldn’t load saved Focus and category choices."
            }
        } catch {
            warning = "Couldn’t load local filing and delivery settings."
        }
    }

    @concurrent
    static func local(file: DraftFile) async -> sending PreparedWorkspace {
        do {
            let url = file.url.deletingLastPathComponent().appending(path: "sample.sqlite")
            let store = try MailDatabase(url: url)
            let source = SampleSource()
            for account in MailSpace.allCases {
                try store.sync(source, in: account)
            }
            return try PreparedWorkspace(
                work: AccountMail(space: .work, threads: store.threads(in: .work)),
                personal: AccountMail(space: .personal, threads: store.threads(in: .personal)),
                file: file, database: store)
        } catch {
            var fallback = PreparedWorkspace(
                work: AccountMail(space: .work, threads: SampleMail.work()),
                personal: AccountMail(space: .personal, threads: SampleMail.inbox(count: 1)),
                file: file, database: nil)
            fallback.warning = "Can’t open the local cache. Showing sample mail."
            return fallback
        }
    }
}
