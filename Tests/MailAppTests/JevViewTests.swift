import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct JevViewTests {
    @Test(arguments: [JevField.category, .focus])
    func reviewKeepsTheSuggestionAndFieldIndependent(first: JevField) throws {
        let id = UUID()
        var decisions: [(JevField, Bool)] = []
        func actions(_ suggestion: MailSuggestion) -> JevMessageActions {
            JevMessageActions(
                state: .suggested(id, suggestion), ask: { Issue.record("Unexpected request") },
                review: { proposal, field, approve in
                    #expect(proposal == id)
                    decisions.append((field, approve))
                })
        }
        let both = actions(MailSuggestion(category: "Shopping", removeFromFocus: true))
        #expect(both.requestTitle == nil)
        both.decide(first, approve: true, event: try click(1))
        let second: JevField = first == .category ? .focus : .category
        let remaining = actions(
            MailSuggestion(category: second == .category ? "Shopping" : nil, removeFromFocus: second == .focus))
        remaining.decide(second, approve: true, event: try click(2))
        remaining.decide(first, approve: true, event: nil)
        remaining.decide(second, approve: false, event: nil)
        try #require(decisions.count == 2)
        #expect(decisions[0] == (first, true))
        #expect(decisions[1] == (second, false))
    }

    @Test func manualRequestsAndRetriesAreAvailableOnlyWhenAppropriate() {
        #expect(actions(.ready).requestTitle == "Ask Delight")
        #expect(actions(.requesting).requestTitle == nil)
        #expect(actions(.unchanged).requestTitle == "Ask Delight Again")
        #expect(actions(.failed("You’re offline.")).requestTitle == "Ask Delight Again")
    }

    @Test func suggestionsUseTheSelectedAccountsCategoryAppearance() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let custom = CategoryAppearance(emoji: "📦", color: .green)
        workspace.session.categorySettings.editing = "Shopping"
        try workspace.saveCategory("Shopping", appearance: custom)
        let change = MailSuggestion(category: "Shopping", removeFromFocus: false)
        var resolved: CategoryAppearance?
        let review = JevSuggestionView(actions: actions(.suggested(UUID(), change))) { name in
            let appearance = workspace.appearance(for: name)
            resolved = appearance
            return appearance
        }
        let host = NSHostingController(rootView: review)
        let size = host.sizeThatFits(in: CGSize(width: 500, height: 1_000))
        #expect(size.height > 0)
        #expect(resolved == custom)
        let text = Text(verbatim: "📦\u{00A0}Shopping")
        let ordinary = try pixels(CategoryLabel(name: "Shopping", appearance: custom))
        let highlighted = try pixels(CategoryLabel(name: "Shopping", appearance: custom, highlighted: true))
        #expect(ordinary == (try pixels(text.foregroundStyle(custom.color.label))))
        #expect(highlighted == (try pixels(text)))
        #expect(ordinary != highlighted)
    }

    @Test func narrowReaderWrapsSuggestionsWithoutLosingControls() {
        _ = NSApplication.shared
        let change = MailSuggestion(category: "Conference travel and accommodation", removeFromFocus: true)
        let review = JevSuggestionView(
            actions: actions(.suggested(UUID(), change)), appearance: CategoryAppearance.suggested(for:))
        let host = NSHostingController(rootView: review)
        let wide = host.sizeThatFits(in: CGSize(width: 680, height: 1_000))
        let narrow = host.sizeThatFits(in: CGSize(width: 260, height: 1_000))
        #expect(narrow.width <= 260)
        #expect(narrow.height > wide.height)
        host.rootView = JevSuggestionView(
            actions: actions(.failed("You’re offline. Try again when you’re connected.")),
            appearance: CategoryAppearance.suggested(for:))
        let failure = host.sizeThatFits(in: CGSize(width: 260, height: 1_000))
        #expect(failure.width <= 260)
        #expect(failure.height > 0)
    }

    private func pixels(_ label: some View) throws -> Data {
        let inheritedRowForeground = Color.red
        let renderer = ImageRenderer(content: label.foregroundStyle(inheritedRowForeground))
        return try #require(renderer.nsImage?.tiffRepresentation)
    }

    private func actions(_ state: JevState) -> JevMessageActions {
        JevMessageActions(
            state: state, ask: { Issue.record("Unexpected request") },
            review: { _, _, _ in Issue.record("Unexpected review") })
    }

    private func click(_ count: Int) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: count, clickCount: count, pressure: 0))
    }
}
