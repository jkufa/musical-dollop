import Foundation

struct FocusStore {
    private let database: MailDatabase
    private let space: MailSpace
    private let category = "focus-sample"
    private let key = "inbox"

    init(url: URL?, space: MailSpace) throws {
        database = try MailDatabase(url: url)
        database.useInteractiveTimeout()
        self.space = space
    }

    func load() throws -> FocusInbox? {
        try database.records(FocusInbox.self, in: space, category: category, key: key).first
    }

    func save(_ inbox: FocusInbox) throws {
        try database.put(inbox, in: space, category: category, key: key)
    }

    func save(_ inbox: FocusInbox, whileTimely: () -> Bool) throws {
        try database.transaction {
            try save(inbox)
            guard whileTimely() else { throw FocusFailure.timeout }
        }
    }
}

extension FocusRunner {
    public static func replaceUnreadableSamples(url: URL, space: MailSpace, categories: [String]) throws {
        let store = try FocusStore(url: url, space: space)
        do {
            _ = try store.load()
        } catch is DecodingError {
            try store.save(FocusInbox(categories: categories))
        }
    }
}
