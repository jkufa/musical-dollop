import Foundation
import SQLite3

public enum MailStoreError: Error {
    case database, malformed, offline, invalidChange, conflict
}

public final class MailDatabase {
    public let url: URL?
    private let connection: OpaquePointer

    public init(url: URL? = nil) throws {
        self.url = url
        if let url {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        guard sqlite3_open(url?.path ?? ":memory:", &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw MailStoreError.database
        }
        connection = handle
        sqlite3_busy_timeout(handle, 2_000)
        try execute(
            """
            CREATE TABLE IF NOT EXISTS records (
                account TEXT NOT NULL, category TEXT NOT NULL, identity TEXT NOT NULL, payload BLOB NOT NULL,
                PRIMARY KEY(account,category,identity)
            )
            """)
    }

    deinit { sqlite3_close(connection) }

    public func useInteractiveTimeout() {
        sqlite3_busy_timeout(connection, 8)
    }

    func transaction<Value>(_ operation: () throws -> Value) throws -> Value {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try operation()
            try execute("COMMIT")
            return result
        } catch {
            sqlite3_exec(connection, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    func contains(in space: MailSpace, category: String, key: String) throws -> Bool {
        var found = false
        try execute(
            "SELECT 1 FROM records WHERE account=? AND category=? AND identity=?", [space.rawValue, category, key]
        ) { _ in
            found = true
        }
        return found
    }

    func put<Value: Encodable>(_ value: Value, in space: MailSpace, category: String, key: String) throws {
        let data = try JSONEncoder().encode(value)
        try execute("INSERT OR REPLACE INTO records VALUES(?,?,?,?)", [space.rawValue, category, key], data)
    }

    func remove(in space: MailSpace, category: String, key: String) throws {
        try execute(
            "DELETE FROM records WHERE account=? AND category=? AND identity=?", [space.rawValue, category, key])
    }

    func recordKeys(in space: MailSpace, category: String) throws -> [String] {
        var keys: [String] = []
        try execute("SELECT identity FROM records WHERE account=? AND category=?", [space.rawValue, category]) { row in
            guard let key = sqlite3_column_text(row, 0) else { throw MailStoreError.database }
            keys.append(String(cString: key))
        }
        return keys
    }

    func records<Value: Decodable>(_ type: Value.Type, in space: MailSpace, category: String, key: String? = nil)
        throws -> [Value]
    {
        let query = "SELECT payload FROM records WHERE account=? AND category=?"
        let predicate = key == nil ? "" : " AND identity=?"
        var result: [Value] = []
        try execute(query + predicate, [space.rawValue, category] + [key].compactMap(\.self)) { row in
            guard let bytes = sqlite3_column_blob(row, 0) else { throw MailStoreError.database }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
            result.append(try JSONDecoder().decode(type, from: data))
        }
        return result
    }

    private func fileKeys(for draft: Draft) -> [String] {
        [draft.space.rawValue, "attachments/" + draft.id.uuidString]
    }

    func storeFiles(for draft: Draft) throws {
        let keys = fileKeys(for: draft)
        try removeFiles(for: draft)
        for file in draft.attachments ?? [] {
            try execute("INSERT INTO records VALUES(?,?,?,?)", keys + [file.id.uuidString], file.data)
        }
    }

    func removeFiles(for draft: Draft) throws {
        try execute("DELETE FROM records WHERE account=? AND category=?", fileKeys(for: draft))
    }

    func fileSize(_ id: UUID, for draft: Draft) throws -> Int? {
        var size: Int?
        try execute(
            "SELECT length(payload) FROM records WHERE account=? AND category=? AND identity=?",
            fileKeys(for: draft) + [id.uuidString]
        ) { size = Int(sqlite3_column_int64($0, 0)) }
        return size
    }

    func readFile(_ id: UUID, for draft: Draft) throws -> Data {
        var data: Data?
        try execute(
            "SELECT payload FROM records WHERE account=? AND category=? AND identity=?",
            fileKeys(for: draft) + [id.uuidString]
        ) { row in
            if let bytes = sqlite3_column_blob(row, 0) {
                data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
            } else {
                data = Data()
            }
        }
        guard let data else { throw MailStoreError.malformed }
        return data
    }

    private func execute(
        _ sql: String, _ parameters: [String] = [], _ data: Data? = nil, read: ((OpaquePointer) throws -> Void)? = nil
    ) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement
        else { throw MailStoreError.database }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in parameters.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, copy) == SQLITE_OK
            else { throw MailStoreError.database }
        }
        if let data {
            let status =
                data.isEmpty
                ? sqlite3_bind_zeroblob(statement, Int32(parameters.count + 1), 0)
                : data.withUnsafeBytes { buffer in
                    sqlite3_bind_blob64(
                        statement, Int32(parameters.count + 1), buffer.baseAddress, UInt64(data.count), copy)
                }
            guard status == SQLITE_OK else { throw MailStoreError.database }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try read?(statement)
            case SQLITE_DONE: return
            default: throw MailStoreError.database
            }
        }
    }
}
