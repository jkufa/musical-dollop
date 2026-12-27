import Foundation
import Synchronization

struct FolderLease: Sendable {
    private static let turns = Mutex<[String: Task<Void, Never>]>([:])
    private static let disk = Mutex(())
    private static let fileName = "owner"
    private let folder: URL
    private let owner = Data(UUID().uuidString.utf8)

    init(signing folder: URL) throws {
        self.folder = folder
        try Self.alone { try owner.write(to: file, options: .atomic) }
    }

    private var file: URL { folder.appending(path: Self.fileName, directoryHint: .notDirectory) }

    static func inTurn<Value: Sendable>(
        for folder: URL, _ work: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let path = path(of: folder)
        let task = turns.withLock { turns in
            let previous = turns[path]
            let task = Task {
                await previous?.value
                return try await work()
            }
            turns[path] = Task { _ = await task.result }
            return task
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static func path(of folder: URL) -> String {
        let parent = folder.deletingLastPathComponent()
        let parts = parent.pathComponents
        let existing = parts.indices.reversed().lazy.compactMap { index in
            resolved(NSString.path(withComponents: Array(parts[...index]))).map { ($0, parts[(index + 1)...]) }
        }.first
        let path = existing.map { NSString.path(withComponents: [$0] + $1) } ?? parent.path
        return (path + "/" + folder.lastPathComponent).lowercased()
    }

    private static func resolved(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func confirm() throws {
        if try isInPlace() { try use { return } }
    }

    private func isInPlace() throws -> Bool {
        try [folder.deletingLastPathComponent(), folder].allSatisfy { try Self.kind(of: $0) == S_IFDIR }
    }

    static func kind(of url: URL) throws -> mode_t? {
        var status = stat()
        if lstat(url.path, &status) == 0 { return status.st_mode & S_IFMT }
        let code = errno
        if [ENOENT, ENOTDIR, ELOOP].contains(code) { return nil }
        throw failure(code)
    }

    static func failure(_ code: Int32) -> POSIXError { POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }

    func use<Value: Sendable>(_ body: () throws -> Value) throws -> Value {
        try Self.alone {
            guard try isInPlace() else { throw ImageStorageError.replaced }
            let signed: Data
            do { signed = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile {
                throw ImageStorageError.replaced
            }
            guard signed == owner else { throw ImageStorageError.replaced }
            return try body()
        }
    }

    static func alone<Value: Sendable>(_ body: () throws -> Value) rethrows -> Value {
        try disk.withLock { _ in try body() }
    }
}
