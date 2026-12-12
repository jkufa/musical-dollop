import MailCore
import Testing

struct FilingTests {
    @Test func archiveAdvancesAndUndoRestoresFilteredSelection() {
        var account = AccountMail(space: .work, threads: SampleMail.work())
        account.choose(.unread)
        account.move(by: 1)
        let original = account.inbox
        let next = original.threads[2]
        account.file(in: .archive)
        #expect(account.inbox.selected == next)
        account.choose(.archive)
        #expect(account.inbox.selected == original.selected)
        account.undo()
        #expect(account.mailbox == .unread)
        #expect(account.inbox.selected == original.selected)
        #expect(account.inbox.threads == original.threads)
        account.choose(.archive)
        #expect(account.inbox.threads.isEmpty)
    }

    @Test func filingUsesOnlyTheCurrentSpacesFolders() {
        var account = AccountMail(space: .personal, threads: SampleMail.inbox(count: 1))
        let first = account.inbox.selected
        account.file(in: .projects)
        account.file(in: .unread)
        #expect(account.inbox.selected == first)
        #expect(account.lastDestination == nil)
        account.file(in: .receipts)
        #expect(account.inbox.selected == nil)
        account.choose(.receipts)
        #expect(account.inbox.selected == first)
        account.file(in: .archive)
        account.undo()
        #expect(account.mailbox == .receipts)
        #expect(account.inbox.selected == first)
        account.undo()
        #expect(account.mailbox == .inbox)
        #expect(account.inbox.selected == first)
    }

    @Test func undoRestoresALargeSampleThreadAfterSwitchingSamples() {
        var account = AccountMail(space: .work, threads: SampleMail.work())
        account.toggleSample()
        account.select(10_000)
        account.file(in: .projects)
        #expect(account.inbox.selected?.id == 9_999)
        account.toggleSample()
        account.undo()
        #expect(account.inbox.selected?.id == 10_000)
    }

    @Test func replyAllIncludesTheOtherParticipant() throws {
        let thread = try #require(SampleMail.work().first)
        let reply = Draft(space: .work, replyingTo: thread)
        let group = Draft(space: .work, replyingTo: thread, all: true)
        #expect(reply.recipient == thread.latest.address)
        #expect(reply.copies.isEmpty)
        #expect(group.copies == "sam@example.com")
        #expect(group.space.address == "studio@example.com")
        #expect(group.subject == "Re: " + thread.subject)
    }
}
