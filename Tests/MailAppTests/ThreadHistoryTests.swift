import MailCore
import Testing

@testable import MailApp

@MainActor
struct ThreadHistoryTests {
    @Test func foldingAReplyImmediatelyReleasesItsInput() throws {
        let app = TestWindow()
        defer { app.close() }
        try app.press("r", 15, .command)
        let editor = try #require(app.workspace.editor)
        try app.focus(DraftText.BodyView.self)
        try app.insert("A quick reply")
        try app.press("\u{1b}", 53)
        #expect(app.workspace.folded === editor)
        #expect(editor.bodyView.window == nil)
        try app.press("j", 38)
        #expect(app.workspace.inbox.selected?.id == 2)
        try app.press("k", 40)
        try app.press("r", 15, .command)
        #expect(app.workspace.editor === editor)
        try app.focus(DraftText.BodyView.self)
        try app.insert(".")
        #expect(editor.draft.body == "A quick reply.")
    }

    @Test func longThreadsStartCompactAndKeepIndividualChoices() throws {
        let thread = try #require(SampleMail.work().first)
        let messages = thread.messages[...]
        var history = ThreadHistory()
        #expect(history.showsPreviews(count: 1))
        #expect(history.showsPreviews(count: 2))
        #expect(!history.showsPreviews(count: messages.count))
        history.togglePreviews(count: messages.count)
        #expect(history.showsPreviews(count: messages.count))
        history.toggle(thread.latest.id)
        #expect(!history.allExpanded(messages))
        history.togglePreviews(count: messages.count)
        history.togglePreviews(count: messages.count)
        #expect(history.isExpanded(thread.latest.id))
    }

    @Test func expandAndCollapseAffectOnlyEarlierMessages() throws {
        let thread = try #require(SampleMail.work().first)
        let earlier = thread.messages.dropLast()
        var history = ThreadHistory()
        history.togglePreviews(count: earlier.count)
        history.toggleAll(earlier)
        #expect(history.showsPreviews(count: earlier.count))
        #expect(history.allExpanded(earlier))
        #expect(!history.isExpanded(thread.latest.id))
        let first = try #require(earlier.first)
        history.toggle(first.id)
        #expect(!history.allExpanded(earlier))
        history.toggleAll(earlier)
        #expect(history.allExpanded(earlier))
        history.toggleAll(earlier)
        #expect(earlier.allSatisfy { !history.isExpanded($0.id) })
        #expect(history.showsPreviews(count: earlier.count))
    }
}
