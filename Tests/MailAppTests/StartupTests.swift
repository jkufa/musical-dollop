import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct StartupTests {
    private let directory = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)

    @Test func restoresBothSpacesAndReconcilesLegacyDraftsBeforePresentingTheInbox() async throws {
        let file = DraftFile(url: directory.appending(path: "drafts.json"))
        let source = SampleMail.work(count: 300)
        let database = try MailDatabase(url: directory.appending(path: "sample.sqlite"))
        let pages = SampleSource(work: source)
        while try database.sync(pages, in: .work, limit: 50) == 50 {
            try Task.checkCancellation()
        }
        try database.file(2, in: .work, destination: .projects)
        var queued = Draft(space: .work, replyingTo: source.first)
        queued.body = "Queued"
        let item = try database.enqueue(queued, due: .distantFuture, settle: true)
        var recovered = Draft(space: .personal, replyingTo: SampleMail.inbox(count: 1).first)
        recovered.body = "Recovered"
        try recovered.attach(name: "proof.bin", data: Data([1, 5, 7]))
        let recalled = try database.enqueue(recovered, due: .distantFuture)
        _ = try database.recall(recalled, in: .personal)
        let unsent = Draft(space: .work)
        try JSONEncoder().encode([queued, unsent]).write(to: file.url)
        let workspace = await Workspace.local(file: file)
        #expect(workspace.storageWarning == nil)
        #expect(workspace.work.mail.threadCount == source.count)
        #expect(workspace.work.mail.inbox.selected?.id == 3)
        #expect(workspace.work.outbox == [item])
        #expect(workspace.personal.outbox.isEmpty)
        #expect(workspace.personal.mail.inbox.selected?.id == 1)
        #expect(workspace.drafts.map(\.draft) == [unsent])
        workspace.run(.space(.personal))
        #expect(workspace.drafts.map(\.draft) == [recovered])
        #expect(try DraftFile(url: file.url).load() == [recovered, unsent])
        #expect(try database.recovered(in: .personal).isEmpty)
        try FileManager.default.removeItem(at: directory)
    }

    @Test func failedStartupSaveLeavesRecoveryForNextLaunch() async throws {
        let file = DraftFile(url: directory.appending(path: "drafts.json"))
        let database = try MailDatabase(url: directory.appending(path: "sample.sqlite"))
        var draft = Draft(space: .work, replyingTo: SampleMail.work().first)
        draft.body = "Recovered"
        let queued = try database.enqueue(draft, due: .distantFuture)
        _ = try database.recall(queued, in: .work)
        let obstacle = file.url.appendingPathExtension("files")
        try Data([5]).write(to: obstacle)
        let blocked = await Workspace.local(file: file)
        #expect(blocked.library.warning != nil)
        #expect(blocked.drafts.map(\.draft) == [draft])
        #expect(try database.recovered(in: .work) == [draft])
        try FileManager.default.removeItem(at: obstacle)
        let reopened = await Workspace.local(file: DraftFile(url: file.url))
        #expect(reopened.library.warning == nil)
        #expect(reopened.drafts.map(\.draft) == [draft])
        #expect(try database.recovered(in: .work).isEmpty)
        #expect(try file.load() == [draft])
        try FileManager.default.removeItem(at: directory)
    }
}
