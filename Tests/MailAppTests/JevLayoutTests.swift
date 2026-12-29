import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct JevLayoutTests {
    nonisolated private static let categorize = "Categorize this conversation as"
    nonisolated private static let removal = "Remove this message from Focus"

    @Test(arguments: [(380, false), (910, false), (910, true)] as [(CGFloat, Bool)], [ColorScheme.light, .dark])
    func suggestionsInTheReaderShareOneArrangement(reader: (width: CGFloat, zen: Bool), scheme: ColorScheme)
        async throws
    {
        let subject = "Your proofs are ready"
        try await RuleTrial.run([subject]) { trial in
            let workspace = trial.workspace
            try await #require(workspace.jevSettings).enable(key: UUID().uuidString)
            let thread = try workspace.thread(subject)
            let target = MailTarget(thread: thread.id, message: thread.latest.id)
            workspace.select(thread.id)
            workspace.askJev(target)
            try await trial.wait { workspace.hasJevSuggestion(in: thread) }

            let view = ThreadReader(thread: thread, reading: reader.zen, replying: false, workspace: workspace)
                .frame(width: reader.width, height: 400)
                .environment(\.colorScheme, scheme)
            let sheet = RuleSheetWindow(view)
            defer { sheet.close() }
            sheet.window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            try await trial.wait(in: sheet) {
                sheet.host.layoutSubtreeIfNeeded()
                return sheet.button("Approve. \(Self.removal)") != nil
            }
            try sheet.saveImage("suggestion-\(Int(reader.width))\(reader.zen ? "-zen" : "")-\(scheme)")

            let rows = try [Self.categorize + " Shopping", Self.removal].map { try Row($0, in: sheet) }
            let column = min(reader.width - 56, 680)
            let left = (reader.width - column) / 2
            #expect(rows.map(\.stacked) == Array(repeating: reader.width == 380, count: 2))
            expectAligned(rows, within: left...(left + column))

            try rows[1].dismiss.press()
            try rows[0].approve.press()
            #expect(try workspace.category(subject) == "Shopping")
            #expect(try workspace.inFocus(subject))
            #expect(!workspace.hasJevSuggestion(in: thread))
        }
    }

    @Test func everyWidthKeepsTheChoicesInStep() throws {
        let arrangements = try stride(from: 260, through: 680, by: 20).map { width in
            let sheet = card("Shopping", width: CGFloat(width))
            defer { sheet.close() }
            let rows = try [Self.categorize + " Shopping", Self.removal].map { try Row($0, in: sheet) }
            expectAligned(rows, within: 0...CGFloat(width))
            #expect(Set(rows.map(\.stacked)).count == 1, "Mixed arrangements at \(width)")
            return rows[0].stacked
        }
        #expect(arrangements.first == true && arrangements.last == false)
        #expect(zip(arrangements, arrangements.dropFirst()).count { $0 != $1 } == 1)
    }

    @Test(arguments: [324, 680] as [CGFloat])
    func aLongCategoryWrapsAndStacksBothChoices(width: CGFloat) throws {
        let category = "Northside Community Printmaking Workshop Newsletters and Events for Members"
        let sheet = card(category, width: width)
        defer { sheet.close() }
        let rows = try ["\(Self.categorize) \(category)", Self.removal].map { try Row($0, in: sheet) }
        #expect(rows.map(\.stacked) == [true, true])
        expectAligned(rows, within: 0...width)
        if width == 324 { #expect(rows[0].text.height > rows[1].text.height * 1.5) }
    }

    @Test(arguments: [324, 680] as [CGFloat])
    func tabVisitsEachChoiceInReadingOrder(width: CGFloat) async throws {
        let sheet = card("Shopping", width: width)
        defer { sheet.close() }
        let rows = try [Self.categorize + " Shopping", Self.removal].map { try Row($0, in: sheet) }
        let expected = rows.flatMap { [$0.approve.name, $0.dismiss.name] }
        let buttons = SheetControl.all(in: sheet.host).filter { $0.role == .button }
        #expect(buttons.map(\.name) == expected)
        guard NSApp.isFullKeyboardAccessEnabled else { return }
        try #require(await sheet.tab(to: rows[0].approve), "\(sheet.summary)")
        var visited = [rows[0].approve.name]
        for _ in 1..<expected.count {
            try await sheet.pressTab()
            visited += buttons.filter(\.isFocused).map(\.name)
        }
        #expect(visited == expected)
    }

    @Test(
        .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled },
        arguments: [[324, 680, 324], [680, 324, 680]] as [[CGFloat]], 0..<4)
    func resizingKeepsFocusOnTheSameButton(widths: [CGFloat], stop: Int) async throws {
        var decisions: [String] = []
        let suggestion = MailSuggestion(category: "Shopping", removeFromFocus: true)
        let actions = JevMessageActions(
            state: .suggested(UUID(), suggestion), ask: { Issue.record("Unexpected request") },
            review: { _, field, approve in decisions.append("\(field) \(approve)") })
        let sheet = RuleSheetWindow(
            JevSuggestionView(actions: actions, appearance: CategoryAppearance.suggested(for:))
                .frame(minWidth: 260, maxWidth: .infinity, minHeight: 220, alignment: .topLeading))
        defer { sheet.close() }
        func buttons() -> [SheetControl] { SheetControl.all(in: sheet.host).filter { $0.role == .button } }
        func resize(to width: CGFloat) async throws {
            sheet.window.setContentSize(NSSize(width: width, height: 220))
            for _ in 0..<5 {
                sheet.host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(5))
                RunLoop.letSwiftUIApplyPendingState()
            }
            try #require(sheet.host.bounds.width == width)
        }

        try await resize(to: widths[0])
        let target = try #require(buttons().dropFirst(stop).first)
        try #require(await sheet.tab(to: target), "\(sheet.summary)")
        for width in widths {
            try await resize(to: width)
            #expect(try Row(Self.removal, in: sheet).stacked == (width == 324))
            #expect(buttons().filter(\.isFocused).map(\.name) == [target.name], "\(width): \(sheet.summary)")
        }
        try sheet.pressSpace()
        #expect(decisions == [["category true", "category false", "focus true", "focus false"][stop]])
    }

    private func card(_ category: String, width: CGFloat) -> RuleSheetWindow {
        let suggestion = MailSuggestion(category: category, removeFromFocus: true)
        let actions = JevMessageActions(
            state: .suggested(UUID(), suggestion), ask: { Issue.record("Unexpected request") },
            review: { _, _, _ in Issue.record("Unexpected review") })
        return RuleSheetWindow(
            JevSuggestionView(actions: actions, appearance: CategoryAppearance.suggested(for:))
                .frame(width: width, height: 220, alignment: .topLeading))
    }

    private func expectAligned(_ rows: [Row], within column: ClosedRange<CGFloat>) {
        for row in rows {
            let (approve, dismiss) = (row.approveFrame, row.dismissFrame)
            for frame in [row.text, approve, dismiss] {
                #expect(frame.width > 0 && frame.height > 0)
                #expect(frame.minX >= column.lowerBound && frame.maxX <= column.upperBound, "\(frame) in \(column)")
            }
            #expect(min(approve.height, dismiss.height) >= MailTheme(density: .comfortable).toolTarget)
            #expect(approve.maxX < dismiss.minX && abs(approve.midY - dismiss.midY) <= 1)
            #expect(row.stacked ? approve.minY >= row.text.maxY : approve.minX >= row.text.maxX + 8)
        }
        for edge in [\Row.text.minX, \.approveFrame.minX, \.dismissFrame.maxX] {
            #expect(abs(rows[0][keyPath: edge] - rows[1][keyPath: edge]) <= 0.5)
        }
        #expect(rows[0].dismissFrame.maxY < rows[1].text.minY)
    }
}

@MainActor
private struct Row {
    let text: CGRect
    let approve: SheetControl
    let dismiss: SheetControl
    let approveFrame: CGRect
    let dismissFrame: CGRect

    var stacked: Bool { approveFrame.midY > text.maxY }

    init(_ title: String, in sheet: RuleSheetWindow) throws {
        let controls = Self.controlsUnderPointer(in: sheet)
        func find(_ role: NSAccessibility.Role, _ name: String) throws -> SheetControl {
            try #require(
                controls.first { $0.role == role && ($0.name == name || $0.text == name) },
                "No “\(name)” in \(controls.map(\.summary))")
        }
        approve = try find(.button, "Approve. \(title)")
        dismiss = try find(.button, "Dismiss. \(title)")
        text = sheet.frame(of: try find(.staticText, title))
        approveFrame = sheet.frame(of: approve)
        dismissFrame = sheet.frame(of: dismiss)
    }
    private static func controlsUnderPointer(in sheet: RuleSheetWindow) -> [SheetControl] {
        let bounds = sheet.host.bounds
        return stride(from: 4, to: bounds.height, by: 8)
            .flatMap { top in stride(from: 10, to: bounds.width, by: 20).map { CGPoint(x: $0, y: top) } }
            .compactMap { point in
                let location = sheet.window.convertPoint(toScreen: sheet.host.convert(point, to: nil))
                return (sheet.host.accessibilityHitTest(location) as? NSObject).map(SheetControl.init)
            }
    }
}
