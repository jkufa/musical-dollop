import Testing

@testable import MailCore

struct MailSearchTests {
    @Test func indexedResultsMatchLocalizedSearch() {
        let threads = SampleMail.work(count: 100)
        var account = AccountMail(space: .work, threads: threads)
        for text in [
            "  ", "pr", "PROOF #4", "to:PROOFS@example.com DAYLIGHT", "TO:studio@example.com",
            "to:proofs", "Zoe martin cafe", "próof", "letters@example.com", "<html", "You wall",
            "type@example.com revisions", "roomSession", "absent", "café", "ZOË", "MARTI\u{301}N",
            "PRÖÕF", "proo\u{308}f #2", "thé", "é", "☕", "文", "I\u{307}n",
        ] {
            let query = MailQuery(text, in: .work)
            account.filter(text)
            #expect(account.inbox.threads == threads.filter { query.matches($0) })
        }
    }

    @Test func largeSampleKeepsSelectionAndHonorsFilingAndReplacement() {
        var account = AccountMail(space: .work, threads: SampleMail.work())
        account.toggleSample()
        account.select(10_000)
        account.filter("recipe")
        #expect(account.inbox.selected?.id == 10_000)
        account.file(in: .projects)
        #expect(!account.inbox.threads.contains { $0.id == 10_000 })
        account.choose(.projects)
        #expect(account.inbox.selected?.id == 10_000)
        account.toggleSample()
        #expect(account.inbox.threads.isEmpty)
        account.undo()
        #expect(account.inbox.selected?.id == 10_000)
        #expect(account.search == "recipe")
        account.filter("")
        #expect(account.inbox.threads.count == 10_000)
        #expect(account.inbox.selected?.id == 10_000)
    }

    @Test func resultsUseCurrentFilingAndRejectReplacementCatalogs() async throws {
        var account = AccountMail(space: .work, threads: SampleMail.work(count: 600))
        let matches = await account.matching("próof")
        let results = try #require(matches)
        account.file(in: .projects)
        account.apply(results)
        #expect(!account.inbox.threads.contains { $0.id == 1 })
        account.choose(.projects)
        #expect(account.inbox.selected?.id == 1)
        account.filter("")
        account.toggleSample()
        account.apply(results)
        #expect(account.search.isEmpty)
        #expect(account.inbox.selected?.id == 1)
    }

    @Test func recipientsAndAliasesBelongToTheirAccount() {
        var personal = AccountMail(space: .personal, threads: SampleMail.inbox(count: 1))
        #expect(personal.aliases.isEmpty)
        personal.filter("to:studio@example.com")
        #expect(personal.inbox.threads.isEmpty)
        personal.filter("to:me@example.com")
        #expect(personal.inbox.selected?.id == 1)
        var work = AccountMail(space: .work, threads: SampleMail.work())
        #expect(work.aliases == ["proofs@example.com"])
        work.filter("to:me@example.com")
        #expect(work.inbox.threads.isEmpty)
    }
}
