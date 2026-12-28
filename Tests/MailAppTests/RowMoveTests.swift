import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@Suite(.serialized)
@MainActor
struct RowMoveTests {
    @Test func oneConversationLeavingOrReturningIsAMove() throws {
        let rows = SampleMail.work(count: 4)
        for (row, thread) in rows.map(\.id).enumerated() {
            let rest = rows.filter { $0.id != thread }
            let left = try #require(RowMove(of: thread, from: rows, to: rest))
            let returned = try #require(RowMove(of: thread, from: rest, to: rows))
            #expect(left.row == row && left.change == .leaves)
            #expect(returned.row == row && returned.change == .returns)
        }
        #expect(RowMove(of: rows[0].id, from: Array(rows.prefix(1)), to: [])?.change == .leaves)
    }

    @Test(arguments: [
        (1, [1, 2, 3], [1, 2, 3]), (1, [1, 2, 3], [1, 3]), (1, [1, 2, 3], [3]), (1, [1, 2, 3], [3, 2]),
        (4, [1, 2, 3], [3, 2, 1, 4]), (1, [1, 2, 3], [2, 4]), (9, [1, 2], [1]), (1, [], [1]),
        (2, [1, 2, 3], [2, 3]), (3, [1, 2, 3, 4], [2, 1, 4]), (1, [1, 2, 3, 4], [2, 4, 3]),
    ])
    func anyOtherChangeIsNot(thread: Int, old: [Int], new: [Int]) {
        let samples = SampleMail.work()
        #expect(RowMove(of: thread, from: old.map { samples[$0 - 1] }, to: new.map { samples[$0 - 1] }) == nil)
    }

    @Test func onlyAMoveThatLeavesTheViewportAloneIsStill() throws {
        func isStill(_ row: Int, from top: CGFloat, count: Int = 100, revealing selection: Int? = nil) throws -> Bool {
            let rows = SampleMail.work(count: count + 1)
            let thread = rows[row].id
            let move = try #require(RowMove(of: thread, from: rows, to: rows.filter { $0.id != thread }))
            let visible = NSRect(x: 0, y: top, width: 300, height: 500)
            return move.keepsViewportStill(visible, rowHeight: 100, count: count, revealing: selection)
        }
        #expect(try isStill(0, from: 0) && isStill(4, from: 0) && isStill(12, from: 1_000))
        #expect(try !isStill(5, from: 0) && !isStill(10, from: 1_030) && !isStill(14, from: 970))
        #expect(try !isStill(12, from: 1_000, revealing: 40))
        #expect(try isStill(97, from: 9_500) && !isStill(97, from: 9_501))
        #expect(try isStill(2, from: 0, count: 2))
    }

    @Test func filingSlidesTheOtherRowsAndUndoReturnsThem() async throws {
        let app = MovingList()
        defer { app.close() }
        let second = try app.row(1)
        let third = try app.row(2)
        try app.press("e", 14)
        #expect(app.ghosts.map(\.thread) == [1])
        #expect(app.ghosts.allSatisfy { !$0.selected })
        #expect(try app.row(0) === second && second.rootView.selection == .emphasized)
        #expect(try app.row(1) === third && third.rootView.selection == .ordinary)
        app.expectFinalState()
        try app.press("z", 6, .command)
        #expect(try app.row(0).rootView.thread.id == 1 && app.row(0).rootView.selection == .emphasized)
        #expect(try app.row(1) === second && second.rootView.selection == .ordinary)
        #expect(app.table.rowView(atRow: 0, makeIfNecessary: false)?.alphaValue == 1)
        app.expectFinalState()
        try await app.expectRest()
    }

    enum Script: CaseIterable {
        case repeated, interrupted, unwound, last, navigated, bottom, clipped, offscreen, single

        var count: Int { self == .single ? 1 : 60 }
        var start: (row: Int, offset: CGFloat) {
            switch self {
            case .repeated, .interrupted, .unwound, .navigated: (26, 170)
            case .last: (59, 400)
            case .bottom: (57, 200)
            case .clipped: (26, -30)
            case .offscreen: (26, 2_000)
            case .single: (0, 0)
            }
        }
        var keys: String {
            switch self {
            case .repeated: "eee"
            case .interrupted: "ezeze"
            case .unwound: "eeezzz"
            case .navigated: "ejjekke"
            case .last, .bottom, .clipped, .offscreen, .single: "ez"
            }
        }
    }

    @Test(arguments: Script.allCases)
    func everyKeyReachesTheSameStateAsReduceMotion(_ script: Script) async throws {
        let moving = MovingList(count: script.count)
        let still = MovingList(count: script.count, reduceMotion: true)
        defer {
            moving.close()
            still.close()
        }
        for app in [moving, still] { app.select(script.start.row, offset: script.start.offset) }
        #expect(moving.state == still.state)
        let originalHeight = moving.table.frame.height
        for key in script.keys {
            for app in [moving, still] {
                switch key {
                case "z": try app.press("z", 6, .command)
                case "j": try app.press("j", 38)
                case "k": try app.press("k", 40)
                default: try app.press("e", 14)
                }
                app.expectFinalState()
            }
            #expect(moving.state == still.state)
            #expect(still.ghosts.isEmpty)
            still.expectExactHeight()
            if moving.rowsInMotion.isEmpty {
                moving.expectExactHeight()
            } else {
                let heightWhileRowsLeave = still.table.frame.height...originalHeight
                #expect(heightWhileRowsLeave.contains(moving.table.frame.height))
            }
        }
        try await moving.expectRest()
        #expect(moving.state == still.state)
        #expect(moving.table.frame.height == still.table.frame.height)
    }

    @Test(arguments: [Script.last, .bottom, .clipped, .offscreen])
    func movesThatShiftTheViewportSnap(_ script: Script) throws {
        let app = MovingList(count: script.count)
        defer { app.close() }
        app.select(script.start.row, offset: script.start.offset)
        try app.press("e", 14)
        #expect(app.rowsInMotion.isEmpty)
        app.expectExactHeight()
    }

    @Test func aRowUnderTheSelectionLeavesWithoutOverlappingText() throws {
        let app = MovingList()
        defer { app.close() }
        let thread = app.workspace.inbox.threads[2]
        let message = app.workspace.session.mail.focusRow(for: thread).message.id
        app.workspace.correctFocus(thread: thread.id, message: message)
        app.layout()
        #expect(app.ghosts.map(\.thread) == [thread.id] && app.ghosts.allSatisfy(\.view.isHidden))
        app.expectFinalState()
        app.table.reloadData()
        app.layout()
        app.workspace.run(.undo)
        app.layout()
        #expect(app.workspace.inbox.selectedIndex == 0 && app.rowsInMotion.isEmpty)
        app.expectFinalState()
    }

    @Test(arguments: [CGFloat(4_000), 0])
    func scrollingMidMoveNeverShowsADisplacedRow(offset: CGFloat) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 170)
        for command in [MailCommand.settle, .undo] {
            app.workspace.run(command)
            app.layout()
            let position = app.table.visibleRect.minY
            app.table.scroll(NSPoint(x: 0, y: offset))
            app.layout()
            #expect(app.visibleRowsInMotion.isEmpty)
            app.expectContent()
            app.table.scroll(NSPoint(x: 0, y: position))
            app.layout()
        }
        try await app.expectRest()
    }

    enum Pointer: CaseIterable {
        case click, menu
    }

    @Test(arguments: ["e", "ee", "ez", "e.z", "ee.zz"], Pointer.allCases)
    func thePointerActsOnTheConversationShownUnderIt(keys: String, pointer: Pointer) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 100)
        try await app.play(keys)
        let row = app.table.selectedRow + 3
        let thread = app.workspace.inbox.threads[row].id
        let shown = try app.shownFrame(of: thread)
        let point = try #require(
            [shown.midY, shown.minY + 4, shown.maxY - 4].map { NSPoint(x: shown.midX, y: $0) }
                .first { app.table.row(at: $0) != row })
        try app.use(pointer, at: point, expecting: thread)
    }

    @Test(arguments: Pointer.allCases)
    func theSpaceAConversationLeavesTakesNoAction(pointer: Pointer) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 100)
        try await app.play("e")
        let ghost = try #require(app.ghosts.first?.view)
        let point = NSPoint(x: ghost.frame.midX, y: ghost.frame.minY + 20)
        try #require(app.table.row(at: point) == app.table.selectedRow)
        app.window.makeFirstResponder(nil)
        try app.use(pointer, at: point, expecting: nil)
        #expect(pointer == .menu || app.window.firstResponder === app.table)
    }

    @Test(arguments: Pointer.allCases)
    func aRestoredConversationShieldsTheRowsUnderIt(pointer: Pointer) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 100)
        try await app.play("e.z")
        let card = app.table.rect(ofRow: 26)
        let point = NSPoint(x: card.midX, y: card.maxY - 10)
        let covered = try app.shownFrame(of: app.workspace.inbox.threads[27].id)
        try #require(covered.contains(point))
        try app.use(pointer, at: point, expecting: app.workspace.inbox.threads[26].id)
    }

    @Test(arguments: Pointer.allCases)
    func aSecondUndoKeepsThePointerOnTheTextShown(pointer: Pointer) async throws {
        let app = MovingList()
        defer { app.close() }
        try await app.play("ee.zz")
        try #require(app.shownFrame(of: 2).insetBy(dx: 0, dy: 12).contains(NSPoint(x: 42, y: 96)))
        try app.use(pointer, at: NSPoint(x: 42, y: 96), expecting: 2)
    }

    @Test(
        arguments: [
            "e", "ee", "eee", "eeeeee", "e.z", "ee.zz", "eee.zzz", "e.zj", "e.zjj", "e.zk", "e.zjje", "ee.zzjj",
            "ee.zze", "ezj", "eezz",
        ], Density.allCases)
    func onlyTheSelectedConversationCoversTheNext(keys: String, density: Density) async throws {
        let app = MovingList(count: 60, density: density)
        defer { app.close() }
        app.select(26, offset: 170)
        try await app.play(keys)
        #expect(app.visibleRowsInMotion.isEmpty == ["j", "k"].contains(keys.last))
        for _ in 0..<5 {
            app.advance(by: 0.03)
            #expect(app.collisions.isEmpty)
        }
        try await app.play(".")
        app.expectFinalState()
    }

    @Test(arguments: Pointer.allCases)
    func aClippedConversationIsReachedAtTheBottomEdge(pointer: Pointer) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        let visible = app.table.visibleRect.height
        app.select(26, offset: (visible - 60).truncatingRemainder(dividingBy: app.table.rowHeight))
        try await app.play("e.z")
        let point = NSPoint(x: 100, y: app.table.visibleRect.maxY - 2)
        let row = app.table.row(at: point) + 1
        let thread = app.workspace.inbox.threads[row].id
        let shown = try app.shownFrame(of: thread)
        try #require(app.table.rect(ofRow: row).minY > point.y && shown.contains(point))
        try app.use(pointer, at: point, expecting: thread)
    }

    @Test(arguments: [CGFloat(40), 3_000], Pointer.allCases)
    func scrollingMidMoveKeepsThePointerOnTheConversationShown(distance: CGFloat, pointer: Pointer) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 100)
        try await app.play("e")
        app.table.scroll(NSPoint(x: 0, y: app.table.visibleRect.minY + distance))
        app.layout()
        app.advance(by: 0)
        let row = distance > 1_000 ? app.table.rows(in: app.table.visibleRect).location + 2 : 27
        let thread = app.workspace.inbox.threads[row].id
        let shown = try app.shownFrame(of: thread)
        #expect((shown == app.table.rect(ofRow: row)) == (distance > 1_000))
        try app.use(pointer, at: NSPoint(x: shown.midX, y: shown.maxY - 4), expecting: thread)
    }

    @Test(arguments: [CGFloat(100), 300, 700])
    func revealingRowsBelowTheMovingListKeepsTheTextApart(distance: CGFloat) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 170)
        try await app.play("eee")
        app.table.scroll(NSPoint(x: 0, y: app.table.visibleRect.minY + distance))
        app.layout()
        app.advance(by: 0)
        app.expectContent()
        #expect(app.collisions.isEmpty)
        #expect(app.visibleRowsInMotion.isEmpty)
    }

    enum Interruption: CaseIterable {
        case density, search, section, arrival
    }

    @Test(arguments: Interruption.allCases)
    func otherChangesSnapAMoveIntoPlace(_ interruption: Interruption) throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(5, offset: 170)
        try app.press("e", 14)
        try #require(!app.rowsInMotion.isEmpty)
        switch interruption {
        case .density: app.workspace.run(.density)
        case .search: app.workspace.session.mail.filter("Recipe")
        case .section: app.workspace.choose(.allMail)
        case .arrival: app.replaceThreads(with: Array(app.workspace.inbox.threads.dropLast()))
        }
        app.layout()
        #expect(app.rowsInMotion.isEmpty)
        app.expectExactHeight()
        app.expectFinalState()
    }

    @Test(arguments: [true, false])
    func onlyANewMoveInAnEnabledListAnimates(enabled: Bool) throws {
        let before = AccountMail(space: .work, threads: SampleMail.work(count: 20))
        var after = before
        after.file(in: .settled)
        var later = after
        later.file(in: .settled)
        let first = try #require(FilingMove(before.inbox.threads[0].id, from: before, to: after))
        let app = BareList(before, BareList.Settings(enabled: enabled))
        defer { app.close() }
        app.show(after, move: first)
        #expect(app.ghosts.isEmpty != enabled)
        app.table.reloadData()
        app.show(before, move: nil)
        app.show(after, move: nil)
        #expect(app.ghosts.isEmpty)
        app.show(later, move: first)
        #expect(app.ghosts.isEmpty)
    }

    @Test func disabledAnimationsSnap() throws {
        let before = AccountMail(space: .work, threads: SampleMail.work(count: 20))
        var after = before
        after.file(in: .settled)
        let move = try #require(FilingMove(before.inbox.threads[0].id, from: before, to: after))
        let app = BareList(before, BareList.Settings(disablesAnimations: true))
        defer { app.close() }
        app.show(after, move: move)
        #expect(app.ghosts.isEmpty && app.table.numberOfRows == 19 && app.table.selectedRow == 0)
    }

    @Test func changingReduceMotionDuringFilingAppliesToUndoWithoutReplayingIt() throws {
        let before = AccountMail(space: .work, threads: SampleMail.work(count: 20))
        var after = before
        after.file(in: .settled)
        let thread = before.inbox.threads[0].id
        let leaves = try #require(FilingMove(thread, from: before, to: after))
        let returns = try #require(FilingMove(thread, from: after, to: before))
        let app = BareList(before)
        defer { app.close() }
        app.show(after, move: leaves)
        try #require(!app.slidingRows.isEmpty)
        app.settings.reduceMotion = true
        app.show(after, move: leaves)
        app.show(before, move: returns)
        #expect(app.ghosts.isEmpty && app.slidingRows.isEmpty)
        app.settings.reduceMotion = false
        app.show(before, move: returns)
        #expect(app.ghosts.isEmpty && app.slidingRows.isEmpty)
        #expect(app.table.numberOfRows == 20 && app.table.selectedRow == 0)
    }

    @Test(arguments: [CGFloat(1), 2], [ColorSchemeContrast.standard, .increased])
    func filingAndUndoMoveUnderEverySelection(scale: CGFloat, contrast: ColorSchemeContrast) throws {
        let before = AccountMail(space: .work, threads: SampleMail.work(count: 20))
        var after = before
        after.file(in: .settled)
        let thread = before.inbox.threads[0].id
        let leaves = try #require(FilingMove(thread, from: before, to: after))
        let returns = try #require(FilingMove(thread, from: after, to: before))
        for (focused, differentiates) in [(true, false), (true, true), (false, false), (false, true)] {
            let app = BareList(
                before, BareList.Settings(contrast: contrast, differentiates: differentiates, scale: scale))
            defer { app.close() }
            if focused { app.focus() }
            let selection = focused ? RowSelection.emphasized : .unemphasized
            #expect(app.selection == selection)
            app.show(after, move: leaves)
            #expect(app.ghosts.map(\.isHidden) == [false] && !app.slidingRows.isEmpty)
            #expect(app.selection == selection)
            let ghost = try #require(app.ghosts.first)
            ghost.prepareForReuse()
            #expect(!ghost.isHidden && ghost.alphaValue == 1 && ghost.layer?.zPosition == 0)
            app.table.reloadData()
            app.show(after, move: nil)
            app.show(before, move: returns)
            #expect(!app.slidingRows.isEmpty && app.selection == selection)
            #expect(app.table.numberOfRows == 20 && app.table.selectedRow == 0)
        }
    }

    @Test(arguments: PaletteVariant.all, [CGFloat(1), 2])
    func onlyASelectedRowHidesTheTextUnderIt(variant: PaletteVariant, scale: CGFloat) throws {
        for density in Density.allCases {
            for differentiates in [false, true] {
                let hides = try RowSelection.allCases.map { selection in
                    let pictures = try [false, true].map { covering in
                        try RowPicture(
                            selection, covering: covering, density: density, variant: variant,
                            differentiates: differentiates, scale: scale)
                    }
                    return pictures[0].inside == pictures[1].inside
                }
                #expect(hides == RowSelection.allCases.map { $0 != .ordinary })
            }
        }
    }

    enum FocusChange: CaseIterable {
        case window, palette
    }

    @Test(arguments: FocusChange.allCases)
    func losingFocusMidMoveKeepsTheTextApart(change: FocusChange) async throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(26, offset: 170)
        try await app.play("e.z")
        #expect(try app.row(26).rootView.selection == .emphasized)
        try #require(!app.visibleRowsInMotion.isEmpty)
        switch change {
        case .window: app.window.deactivate()
        case .palette: try app.openPalette()
        }
        app.layout()
        #expect(try app.row(26).rootView.selection == .unemphasized)
        #expect(!app.visibleRowsInMotion.isEmpty)
        for _ in 0..<5 {
            app.advance(by: 0.03)
            #expect(app.collisions.isEmpty)
        }
        try await app.play(".")
        app.expectContent()
    }

    @Test func arrivingMailKeepsTheScrolledConversationInPlace() throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        app.select(10, offset: 0)
        app.table.scroll(NSPoint(x: 0, y: 2_030))
        app.layout()
        let all = app.workspace.inbox.threads
        let row = app.table.rows(in: app.table.visibleRect).location
        for threads in [Array(all.dropFirst().prefix(3) + all.dropFirst(5)), all, Array(all.dropFirst(2))] {
            let selected = app.workspace.inbox.selected?.id
            app.replaceThreads(with: threads)
            let shown = try #require(threads.firstIndex { $0.id == all[row].id })
            if selected == app.workspace.inbox.selected?.id {
                #expect(
                    app.table.rect(ofRow: shown).minY - app.table.visibleRect.minY == app.table.rect(ofRow: row).minY
                        - 2_030)
            }
            app.expectContent()
        }
    }

    @Test func arrivingMailShowsAtTheTop() throws {
        let app = MovingList(count: 60)
        defer { app.close() }
        let all = app.workspace.inbox.threads
        app.replaceThreads(with: Array(all.dropFirst()))
        app.select(3, offset: 1_000)
        try #require(app.table.visibleRect.minY == 0)
        app.replaceThreads(with: all)
        #expect(app.table.visibleRect.minY == 0 && app.table.selectedRow == 4)
        app.expectContent()
    }
}

@MainActor
private final class MovingList {
    struct Ghost {
        let view: InboxRowView
        let thread: Int?
        let selected: Bool
    }

    struct State: Equatable {
        let threads: [Int]
        let selection: Int
        let top: CGFloat
        let rowsEnd: CGFloat
        let highlighted: [Int]
        let aboveSelection: [Int]
    }

    let workspace: Workspace
    let table: ConversationTable
    private let app: TestWindow

    var window: KeyTestWindow { app.window }

    init(count: Int = 12, density: Density = .comfortable, reduceMotion: Bool = false) {
        workspace = Workspace(threads: SampleMail.work(count: count))
        if workspace.density != density { workspace.run(.density) }
        app = TestWindow(workspace: workspace, reduceMotion: reduceMotion)
        guard let table = app.table else { preconditionFailure("The window has no conversation list") }
        self.table = table
        app.window.drawUnseen()
        app.window.activate()
        app.window.makeFirstResponder(table)
        layout()
    }

    private func cell(in view: NSView) -> NSHostingView<InboxRow>? {
        view.subviews.lazy.compactMap { $0 as? NSHostingView<InboxRow> }.first
    }

    private var rowViews: [InboxRowView] { table.subviews.compactMap { $0 as? InboxRowView } }

    private var visibleRows: Range<Int> { Range(table.rows(in: table.visibleRect)) ?? 0..<0 }

    var ghosts: [Ghost] {
        rowViews.filter { table.row(for: $0) < 0 }.map { view in
            let row = cell(in: view)?.rootView
            return Ghost(view: view, thread: row?.thread.id, selected: row?.selected == true)
        }
    }

    var state: State {
        let rows = rowViews.map { (table.row(for: $0), cell(in: $0)?.rootView) }.sorted { $0.0 < $1.0 }
            .filter { visibleRows.contains($0.0) }
        return State(
            threads: rows.compactMap { $0.1?.thread.id }, selection: table.selectedRow, top: table.visibleRect.minY,
            rowsEnd: table.rect(ofRow: table.numberOfRows - 1).maxY,
            highlighted: rows.filter { $0.1?.selected == true }.map(\.0),
            aboveSelection: rows.filter { $0.1?.aboveSelection == true }.map(\.0))
    }

    private func motion(of view: InboxRowView) -> String? {
        let row = table.row(for: view)
        let place = row < 0 ? nil : table.rect(ofRow: row)
        let animations = view.layer?.animationKeys() ?? []
        guard view.frame != place || view.alphaValue != 1 || view.isHidden || !animations.isEmpty else { return nil }
        return "Row \(row) at \(view.frame.minY) for \(place?.minY ?? -1), alpha \(view.alphaValue), \(animations)"
    }

    var rowsInMotion: [String] { rowViews.compactMap(motion) }

    var visibleRowsInMotion: [String] {
        rowViews.filter { visibleRows.contains(table.row(for: $0)) }.compactMap(motion)
    }

    func expectContent(_ location: SourceLocation = #_sourceLocation) {
        #expect(table.numberOfRows == workspace.inbox.threads.count, sourceLocation: location)
        #expect(table.selectedRow == workspace.inbox.selectedIndex ?? -1, sourceLocation: location)
        #expect(state.threads == workspace.inbox.threads[visibleRows].map(\.id), sourceLocation: location)
    }

    private var exactHeight: CGFloat {
        max(state.rowsEnd, table.enclosingScrollView?.contentSize.height ?? 0)
    }

    private var hasFinishedMovingAndResizing: Bool {
        rowsInMotion.isEmpty && table.frame.height == exactHeight
    }

    func expectExactHeight(_ location: SourceLocation = #_sourceLocation) {
        #expect(table.frame.height == exactHeight, sourceLocation: location)
    }

    func expectFinalState(_ location: SourceLocation = #_sourceLocation) {
        expectContent(location)
        let selected = workspace.inbox.selectedIndex.map { [$0] } ?? []
        #expect(state.highlighted == selected, sourceLocation: location)
        #expect(state.aboveSelection == selected.map { $0 - 1 }.filter(visibleRows.contains), sourceLocation: location)
        #expect(app.window.firstResponder === table, sourceLocation: location)
        #expect(
            selected.allSatisfy { table.visibleRect.contains(table.rect(ofRow: $0)) }, sourceLocation: location)
        #expect(
            visibleRows.allSatisfy { row in
                let rect = table.rect(ofRow: row)
                return table.row(at: NSPoint(x: rect.midX, y: rect.midY)) == row
            }, sourceLocation: location)
    }

    func expectRest(_ location: SourceLocation = #_sourceLocation) async throws {
        CATransaction.flush()
        let deadline = ContinuousClock.now + .seconds(3)
        var turns = 0
        while !hasFinishedMovingAndResizing,
            turns < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(5))
            RunLoop.letSwiftUIApplyPendingState()
            turns += 1
        }
        #expect(rowsInMotion.isEmpty, sourceLocation: location)
        expectExactHeight(location)
        expectContent(location)
    }

    func row(_ index: Int) throws -> NSHostingView<InboxRow> { try app.row(index) }

    func openPalette() throws {
        workspace.showPalette()
        layout()
        try app.focusPalette()
    }

    func select(_ row: Int, offset: CGFloat) {
        workspace.select(workspace.inbox.threads[row].id)
        layout()
        table.scroll(NSPoint(x: 0, y: max(0, table.rect(ofRow: row).minY - offset)))
        layout()
    }

    func replaceThreads(with threads: [MailThread]) {
        var mail = AccountMail(space: .work, threads: threads)
        if let selected = workspace.inbox.selected?.id { mail.select(selected) }
        workspace.session.mail = mail
        layout()
    }

    func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        try app.press(key, code, flags)
    }

    func play(_ keys: String) async throws {
        hold()
        for key in keys {
            switch key {
            case ".":
                table.layer?.speed = 1
                table.layer?.timeOffset = 0
                try await expectRest()
                hold()
            case "z": try press("z", 6, .command)
            case "j": try press("j", 38)
            case "k": try press("k", 40)
            default: try press("e", 14)
            }
            advance(by: 0.03)
            #expect(collisions.isEmpty, "After \(key) in \(keys)")
        }
    }

    private func hold() {
        guard let layer = table.layer else { preconditionFailure("The list has not been drawn") }
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = now
        CATransaction.flush()
    }

    func advance(by seconds: Double) {
        CATransaction.flush()
        table.layer?.timeOffset += seconds
        CATransaction.flush()
    }

    func shownFrame(of thread: Int) throws -> NSRect {
        let view = rowViews.first { table.row(for: $0) >= 0 && cell(in: $0)?.rootView.thread.id == thread }
        return try #require(view?.layer?.presentation()?.frame, "Conversation \(thread) is not shown")
    }

    var collisions: [String] {
        let rows = visibleRows
        let frames = rows.map { row in
            table.rowView(atRow: row, makeIfNecessary: false)?.layer?.presentation()?.frame ?? table.rect(ofRow: row)
        }
        return zip(rows, zip(frames, frames.dropFirst()))
            .filter { row, frames in row != table.selectedRow && frames.1.minY < frames.0.maxY - 1 }
            .map { row, frames in "Row \(row) ends at \(frames.0.maxY) but the next starts at \(frames.1.minY)" }
    }

    func use(
        _ pointer: RowMoveTests.Pointer, at point: NSPoint, expecting thread: Int?,
        _ location: SourceLocation = #_sourceLocation
    ) throws {
        let threads = workspace.inbox.threads.map(\.id)
        let selected = workspace.inbox.selected?.id
        switch pointer {
        case .click:
            try click(at: point)
            #expect(workspace.inbox.selected?.id == thread ?? selected, sourceLocation: location)
        case .menu:
            table.menu(for: try event(.rightMouseDown, at: point))?.performActionForItem(at: 0)
            layout()
        }
        advance(by: 0.01)
        #expect(collisions.isEmpty, sourceLocation: location)
        let removed = pointer == .menu ? thread : nil
        #expect(workspace.inbox.threads.map(\.id) == threads.filter { $0 != removed }, sourceLocation: location)
    }

    private func click(at point: NSPoint) throws {
        window.releaseForTracking = try event(.leftMouseUp, at: point)
        table.mouseDown(with: try event(.leftMouseDown, at: point))
        window.releaseForTracking = nil
        RunLoop.letSwiftUIApplyPendingState()
        layout()
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: table.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }

    func layout() {
        app.host.needsLayout = true
        app.host.layoutSubtreeIfNeeded()
        app.host.displayIfNeeded()
    }

    func close() { app.close() }
}

@MainActor
private final class BareList {
    struct Settings {
        var enabled = true
        var disablesAnimations = false
        var reduceMotion = false
        var contrast = ColorSchemeContrast.standard
        var differentiates = false
        var scale: CGFloat = 2
    }

    let table: ConversationTable
    private let window = KeyTestWindow(
        contentRect: NSRect(x: 0, y: 0, width: 360, height: 620), styleMask: .titled, backing: .buffered, defer: false)
    private let host: NSHostingView<AnyView>
    var settings: Settings

    init(_ mail: AccountMail, _ settings: Settings = Settings()) {
        _ = NSApplication.shared
        self.settings = settings
        host = NSHostingView(rootView: Self.root(mail, move: nil, settings))
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.drawUnseen()
        func find(in view: NSView) -> ConversationTable? {
            view as? ConversationTable ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        guard let table = find(in: host) else { preconditionFailure("The window has no conversation list") }
        self.table = table
    }

    private var rowViews: [InboxRowView] { table.subviews.compactMap { $0 as? InboxRowView } }

    var ghosts: [InboxRowView] { rowViews.filter { table.row(for: $0) < 0 } }

    var slidingRows: [InboxRowView] { rowViews.filter { $0.layer?.animation(forKey: "position") != nil } }

    var selection: RowSelection? { rowViews.first { table.row(for: $0) == table.selectedRow }?.selection }

    func focus() {
        window.activate()
        window.makeFirstResponder(table)
    }

    func show(_ mail: AccountMail, move: FilingMove?) {
        host.rootView = Self.root(mail, move: move, settings)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private static func root(_ mail: AccountMail, move: FilingMove?, _ settings: Settings) -> AnyView {
        AnyView(
            InboxList(
                threads: mail.inbox.threads, selectedIndex: mail.inbox.selectedIndex,
                onSelect: { _ in Issue.record("Unexpected selection") }, mail: mail, move: move
            )
            .disabled(!settings.enabled)
            .environment(\._accessibilityReduceMotion, settings.reduceMotion)
            .environment(\._colorSchemeContrast, settings.contrast)
            .environment(\._accessibilityDifferentiateWithoutColor, settings.differentiates)
            .environment(\.displayScale, settings.scale)
            .transaction { $0.disablesAnimations = settings.disablesAnimations })
    }
}

@MainActor
private struct RowPicture {
    let inside: [[UInt8]]

    init(
        _ selection: RowSelection, covering: Bool, density: Density, variant: PaletteVariant, differentiates: Bool,
        scale: CGFloat
    ) throws {
        let theme = MailTheme(density: density)
        let threads = SampleMail.work(count: 2)
        let host = NSHostingView(
            rootView: InboxRow(thread: threads[0], theme: theme, selection: selection)
                .background(alignment: .top) {
                    if covering {
                        InboxRow(thread: threads[1], theme: theme, selection: .ordinary).offset(y: 9)
                    }
                }
                .background(theme.colors.listBackground)
                .environment(\._colorSchemeContrast, variant.contrast)
                .environment(\._accessibilityDifferentiateWithoutColor, differentiates)
                .environment(\.displayScale, scale))
        host.appearance = NSAppearance(named: variant.scheme == .dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: host.fittingSize.height.rounded(.up))
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale),
                pixelsHigh: Int(host.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32))
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.bitmapData)
        let columns = Int(14 * scale)..<Int((host.bounds.width - 14) * scale)
        let rows = Int(2 * scale)..<Int((host.bounds.height - 2) * scale)
        inside = rows.map { row in
            Array(
                UnsafeBufferPointer(
                    start: data + row * bitmap.bytesPerRow + columns.lowerBound * 4, count: columns.count * 4))
        }
    }
}
