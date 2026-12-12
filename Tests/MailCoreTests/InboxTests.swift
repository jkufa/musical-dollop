import MailCore
import Testing

struct InboxTests {
    @Test func emptyInboxIgnoresNavigation() {
        var inbox = Inbox(threads: [])
        #expect(inbox.selected == nil)
        inbox.select(id: 1)
        inbox.move(by: 1)
        inbox.move(by: -1)
        #expect(inbox.selectedIndex == nil)
        #expect(inbox.selected == nil)
    }

    @Test func selectionUsesIdentityInTheDisplayedOrder() {
        let threads = Array(SampleMail.inbox(count: 6).reversed())
        var inbox = Inbox(threads: threads)
        #expect(inbox.selected == threads.first)
        inbox.select(id: threads[3].id)
        #expect(inbox.selectedIndex == 3)
        inbox.select(id: -1)
        #expect(inbox.selected == threads[3])
        inbox.move(by: 1)
        #expect(inbox.selected == threads[4])
        inbox.move(by: -2)
        #expect(inbox.selected == threads[2])
        #expect(inbox.threads == threads)
    }

    @Test(arguments: [1, 2, 12])
    func movementStopsAtEitherEnd(count: Int) {
        var inbox = Inbox(threads: SampleMail.inbox(count: count))
        inbox.move(by: -1)
        #expect(inbox.selectedIndex == 0)
        inbox.move(by: .max)
        inbox.move(by: .max)
        #expect(inbox.selectedIndex == count - 1)
        inbox.move(by: 1)
        #expect(inbox.selected == inbox.threads.last)
        inbox.move(by: .min)
        #expect(inbox.selected == inbox.threads.first)
    }

    @Test func fixtureCountsAndStableIdentity() {
        #expect(SampleMail.inbox(count: -1).isEmpty)
        #expect(SampleMail.inbox(count: 0).isEmpty)
        let threads = SampleMail.inbox(count: 10_000)
        #expect(threads.count == 10_000)
        #expect(threads.prefix(32).elementsEqual(SampleMail.inbox(count: 32)))
        #expect(Set(threads.map(\.id)).count == threads.count)
        let messages = threads.flatMap(\.messages)
        #expect(Set(messages.map(\.id)).count == messages.count)
        #expect(threads.allSatisfy { $0.latest == $0.messages.last })
        #expect(messages.allSatisfy { $0.address.hasSuffix("@example.com") })
    }

    @Test func walkthroughIncludesConversationAndStandaloneNewsletter() throws {
        let threads = SampleMail.inbox(count: 2)
        let conversation = try #require(threads.first)
        #expect(conversation.messages.count == 3)
        #expect(conversation.messages.first?.address == conversation.latest.address)
        #expect(conversation.messages[1].address != conversation.latest.address)
        let newsletter = try #require(threads.last)
        #expect(newsletter.messages.count == 1)
        guard case .html(let fragment) = newsletter.latest.body else {
            Issue.record("Expected HTML in the newsletter")
            return
        }
        #expect(fragment.contains("<table"))
        #expect(!fragment.contains("https://"))
        #expect(!fragment.contains("http://"))
    }
}
