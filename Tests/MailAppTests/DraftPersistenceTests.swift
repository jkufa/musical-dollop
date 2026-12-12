import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct DraftPersistenceTests {
    private let directory = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
    private var url: URL { directory.appending(path: "drafts.json") }
    private var files: URL { url.appendingPathExtension("files") }

    @Test func migratesLegacyDraftsAndReusesUnchangedFiles() async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = DraftFile(url: url)
        var reply = Draft(space: .work, replyingTo: SampleMail.work().first)
        reply.body = "Proofs"
        try reply.attach(name: "proof.bin", data: Data(repeating: 7, count: 32_768))
        let other = Draft(space: .personal)
        try JSONEncoder().encode([reply, other]).write(to: url)
        #expect(try file.load() == [reply, other])
        try file.save([reply, other])
        let before = Set(try manager.contentsOfDirectory(atPath: files.path))
        #expect(before.count == 3)
        let name = try #require(before.first { $0.hasSuffix(".attachment") })
        let attachment = files.appending(path: name)
        let attributes = try manager.attributesOfItem(atPath: attachment.path)
        let original = try #require(attributes[.systemFileNumber] as? NSNumber)
        reply.caret = 3
        try await file.autosave([reply, other])
        let after = Set(try manager.contentsOfDirectory(atPath: files.path))
        #expect(after.count == 3)
        #expect(after.intersection(before).count == 2)
        let updated = try manager.attributesOfItem(atPath: attachment.path)
        #expect(updated[.systemFileNumber] as? NSNumber == original)
        #expect(try DraftFile(url: url).load() == [reply, other])
        let unrelated = files.appending(path: UUID().uuidString + ".draft")
        try manager.createDirectory(at: unrelated, withIntermediateDirectories: false)
        try file.save([other])
        #expect(!manager.fileExists(atPath: attachment.path))
        #expect(manager.fileExists(atPath: unrelated.path))
        #expect(try DraftFile(url: url).load() == [other])
        try manager.removeItem(at: directory)
    }

    @Test func failedMigrationKeepsLegacyDraftsReadable() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = Draft(space: .work)
        try JSONEncoder().encode([original]).write(to: url)
        try Data("blocked".utf8).write(to: files)
        let library = DraftLibrary(file: DraftFile(url: url))
        let editor = try #require(library.editors.first)
        editor.draft.body = "Updated"
        library.save()
        #expect(library.warning != nil)
        #expect(try DraftFile(url: url).load() == [original])
        try manager.removeItem(at: files)
        library.save()
        #expect(library.warning == nil)
        #expect(try DraftFile(url: url).load() == [editor.draft])
        try manager.removeItem(at: directory)
    }

    @Test func damagedAttachmentDoesNotGetSilentlyDiscarded() throws {
        let file = DraftFile(url: url)
        var draft = Draft(space: .work)
        try draft.attach(name: "proof.bin", data: Data(repeating: 2, count: 128))
        try file.save([draft])
        let original = try Data(contentsOf: url)
        let attachment = try #require(draft.attachments?.first)
        try Data().write(to: files.appending(path: attachment.id.uuidString + ".attachment"))
        let reopened = DraftLibrary(file: DraftFile(url: url))
        #expect(reopened.warning != nil)
        reopened.save()
        #expect(try Data(contentsOf: url) == original)
        try file.save([draft])
        #expect(try DraftFile(url: url).load() == [draft])
        try FileManager.default.removeItem(at: directory)
    }

    @Test func cancelledAutosaveCannotReplaceAnExplicitFlush() async throws {
        let file = DraftFile(url: url)
        let library = DraftLibrary(file: file)
        let editor = library.start(Draft(space: .personal))
        let stale = editor.draft
        let pending = Task { try await file.autosave([stale]) }
        pending.cancel()
        editor.draft.body = "Newest"
        editor.draft.caret = 6
        library.save()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(try DraftFile(url: url).load() == [editor.draft])
        library.remove(editor)
        #expect(try DraftFile(url: url).load().isEmpty)
        try FileManager.default.removeItem(at: directory)
    }

    @Test func quittingDuringImportFlushesTheCompleteDraft() async throws {
        let file = DraftFile(url: url)
        let library = DraftLibrary(file: file)
        let editor = library.start(Draft(space: .work))
        let sample = directory.appending(path: "proof.bin")
        let data = Data(repeating: 31, count: 100_000)
        try data.write(to: sample)
        editor.importFile(at: sample)
        try #require(editor.importTask != nil)
        await library.finishImportsAndSave()
        #expect(editor.importTask == nil)
        #expect(try DraftFile(url: url).load().first?.attachments?.first?.data == data)
        try FileManager.default.removeItem(at: directory)
    }

    @Test func recoveringAnAttachedDraftPreservesConflictingSavedEdits() throws {
        let file = DraftFile(url: url)
        let database = try MailDatabase()
        var draft = Draft(space: .work, replyingTo: SampleMail.work().first)
        draft.body = "Saved text"
        try file.save([draft])
        draft.body = "Queued text"
        try draft.attach(name: "sample", data: Data([12, 34]))
        let queued = try database.enqueue(draft, due: .distantFuture)
        _ = try database.recall(queued, in: .work)
        let restored = Workspace(file: file, database: database)
        #expect(restored.storageWarning != nil)
        #expect(try database.recovered(in: .work).isEmpty)
        let reopened = Workspace(file: DraftFile(url: url), database: database)
        #expect(reopened.drafts.count == 2)
        #expect(reopened.drafts.first?.draft == draft)
        #expect(reopened.drafts.last?.draft.body == "Saved text")
        #expect(reopened.drafts.last?.draft.id != draft.id)
        try FileManager.default.removeItem(at: directory)
    }

    @Test func importPreventsSendingUntilTheFileIsReadyAndKeepsLaterEdits() async throws {
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        editor.draft.body = "Here"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sample = directory.appending(path: "proof.txt")
        let bytes = Data("Sample".utf8)
        try bytes.write(to: sample)
        editor.importFile(at: sample)
        #expect(!workspace.enabled(.schedule))
        workspace.send()
        #expect(workspace.session.outbox.isEmpty)
        editor.draft.body = "Here you go."
        await editor.importTask?.value
        #expect(editor.ready)
        #expect(!editor.importFailed)
        #expect(editor.draft.body == "Here you go.")
        #expect(editor.draft.attachments?.first?.data == bytes)
        try FileManager.default.removeItem(at: directory)
        editor.importFile(at: sample)
        await editor.importTask?.value
        #expect(editor.importFailed)
        #expect(editor.ready)
        #expect(editor.draft.attachments?.count == 1)
    }
}
