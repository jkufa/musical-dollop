extension MailDatabase {
    func restoreLocation(_ item: Delivery, in space: MailSpace) throws {
        guard let thread = item.settledThread else { return }
        if let current = try placement(thread, in: space), current.owner == item.id {
            try save(item.previousLocation ?? current.moved(to: .inbox), in: space)
        }

        for var dependent in try records(Delivery.self, in: space, category: "outbox")
        where dependent.previousLocation?.owner == item.id {
            guard dependent.settledThread == thread, let previous = dependent.previousLocation,
                try payload(dependent, in: space).delivery == dependent
            else { throw MailStoreError.conflict }
            dependent.previousLocation = item.previousLocation ?? previous.moved(to: .inbox)
            try put(dependent, in: space, category: "outbox", key: dependent.id.uuidString)
        }
    }
}
