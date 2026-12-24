extension MailDatabase {
    func focusThreadIDs(in space: MailSpace) throws -> Set<Int> {
        Set(try recordKeys(in: space, category: "focus").compactMap(Int.init))
    }

    func focusRecord(for id: Int, in space: MailSpace) throws -> MailFocus? {
        guard var record = try records(MailFocus.self, in: space, category: "focus", key: String(id)).first
        else { return nil }
        guard record.thread == id else { throw MailStoreError.malformed }
        record.markSaved()
        return record
    }
}

extension MailFocus {
    mutating func markSaved() {
        savedCategory = category
        savedMessages = messages
    }

    func savingChanges(in database: MailDatabase, space: MailSpace) throws -> MailFocus? {
        var current = try database.focusRecord(for: thread, in: space) ?? MailFocus(thread: thread)
        if category != savedCategory { current.category = category }
        for id in Set(messages.keys).union(savedMessages.keys) where messages[id] != savedMessages[id] {
            current.messages[id] = messages[id]
        }
        guard current.category != nil || !current.messages.isEmpty else {
            try database.remove(in: space, category: "focus", key: String(thread))
            return nil
        }
        try database.put(current, in: space, category: "focus", key: String(thread))
        current.markSaved()
        return current
    }
}

extension AccountMail {
    public mutating func restoreFocus(from database: MailDatabase) throws {
        let identifiers = try database.focusThreadIDs(in: space)
        var restored: [Int: MailFocus] = [:]
        var malformed = false
        for id in identifiers {
            do {
                restored[id] = try database.focusRecord(for: id, in: space)
            } catch is DecodingError {
                malformed = true
            } catch MailStoreError.malformed {
                malformed = true
            }
        }
        focus = restored
        discardFocusUndo()
        reloadAfterEdit()
        if malformed { throw MailStoreError.malformed }
    }

    public mutating func saveFocus(thread id: Int, to database: MailDatabase) throws {
        guard thread(id) != nil, let changes = focus[id] else { throw MailStoreError.invalidChange }
        let saved = try database.transaction {
            if let previousPlacement, previousPlacement.thread == id, let placement = placements[id] {
                let stored = try database.placement(id, in: space)
                guard stored == previousPlacement || stored == placement else { throw MailStoreError.conflict }
                try database.put(placement, in: space, category: "location", key: String(id))
            }
            return try changes.savingChanges(in: database, space: space)
        }
        focus[id] = saved
        if changes.category != saved?.category || changes.messages != (saved?.messages ?? [:]) {
            reloadAfterEdit()
        }
    }
}
