import Foundation
import Synchronization

public final class DraftFile: Sendable {
    private struct Manifest: Codable {
        let revisions: [UUID]
    }

    private struct Revision {
        let id: UUID
        let draft: Draft
        var name: String { id.uuidString + ".draft" }
    }

    public let url: URL
    private let folder: URL
    private let saved = Mutex<[UUID: Revision]>([:])

    public init(url: URL) {
        self.url = url
        folder = url.appendingPathExtension("files")
    }

    public func load() throws -> [Draft] {
        try saved.withLock { cache in
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            guard let manifest = try? decoder.decode(Manifest.self, from: data) else {
                return try decoder.decode([Draft].self, from: data)
            }
            var current: [UUID: Revision] = [:]
            let drafts = try manifest.revisions.map { id in
                let payload = try Data(contentsOf: folder.appending(path: id.uuidString + ".draft"))
                let draft = try decoder.decode(DraftRecord.self, from: payload).restored { attachment in
                    try Data(contentsOf: folder.appending(path: attachment.uuidString + ".attachment"))
                }
                current[draft.id] = Revision(id: id, draft: draft)
                return draft
            }
            cache = current
            return drafts
        }
    }

    @concurrent
    public func autosave(_ drafts: [Draft]) async throws {
        try commit(drafts, automatic: true)
    }

    public func save(_ drafts: [Draft]) throws {
        try commit(drafts, automatic: false)
    }

    private func commit(_ drafts: [Draft], automatic: Bool) throws {
        try saved.withLock { cache in
            if automatic { try Task.checkCancellation() }
            let manager = FileManager.default
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let existing = Set(try manager.contentsOfDirectory(atPath: folder.path))
            var current: [UUID: Revision] = [:]
            var live: Set<String> = []
            let revisions = try drafts.map { draft in
                for file in draft.attachments ?? [] {
                    let name = file.id.uuidString + ".attachment"
                    if live.insert(name).inserted {
                        try store(file.data, at: folder.appending(path: name), exists: existing.contains(name))
                    }
                }
                let revision: Revision
                if let previous = cache[draft.id], previous.draft == draft, existing.contains(previous.name) {
                    revision = previous
                } else {
                    revision = Revision(id: UUID(), draft: draft)
                    let data = try JSONEncoder().encode(DraftRecord(draft))
                    try data.write(to: folder.appending(path: revision.name), options: .atomic)
                }
                current[draft.id] = revision
                live.insert(revision.name)
                return revision.id
            }
            try JSONEncoder().encode(Manifest(revisions: revisions)).write(to: url, options: .atomic)
            cache = current
            try removeObsoleteFiles(existing.subtracting(live))
        }
    }

    private func store(_ data: Data, at destination: URL, exists: Bool) throws {
        if exists {
            let values = try destination.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { throw MailStoreError.malformed }
            if values.fileSize == data.count { return }
        }
        try data.write(to: destination, options: .atomic)
    }

    private func removeObsoleteFiles(_ names: Set<String>) throws {
        for name in names {
            let item = folder.appending(path: name)
            guard ["draft", "attachment"].contains(item.pathExtension),
                UUID(uuidString: item.deletingPathExtension().lastPathComponent) != nil,
                try item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { continue }
            try FileManager.default.removeItem(at: item)
        }
    }
}
