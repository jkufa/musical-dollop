import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct InboxListTests {
    @Test func hiddenListCannotAcceptFocus() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        let list = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 0,
            onSelect: workspace.select
        )
        let host = NSHostingView(rootView: list.disabled(false))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        #expect(table.acceptsFirstResponder)
        host.rootView = list.disabled(true)
        host.layoutSubtreeIfNeeded()
        #expect(!table.acceptsFirstResponder)
        host.rootView = list.disabled(false)
        host.layoutSubtreeIfNeeded()
        #expect(table.acceptsFirstResponder)
    }

    @Test func changingDensityKeepsSelectedRowInView() throws {
        _ = NSApplication.shared
        let workspace = Workspace(threads: SampleMail.inbox(count: 10_000))
        let list = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 7_199,
            onSelect: workspace.select
        )
        let host = NSHostingView(rootView: list.environment(\.mailTheme, MailTheme(density: .comfortable)))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        let height = table.rowHeight
        let selected = table.selectedRow
        #expect(selected == 7_199)
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: selected).minY - 100))
        host.rootView = list.environment(\.mailTheme, MailTheme(density: .compact))
        host.layoutSubtreeIfNeeded()
        #expect(table.selectedRow == selected)
        #expect(table.rowHeight < height)
        #expect(table.rect(ofRow: selected).minY - table.visibleRect.minY == 100)
        table.scroll(NSPoint(x: 0, y: table.rect(ofRow: selected).maxY - table.visibleRect.height))
        host.rootView = list.environment(\.mailTheme, MailTheme(density: .comfortable))
        host.layoutSubtreeIfNeeded()
        #expect(table.selectedRow == selected)
        #expect(table.visibleRect.contains(table.rect(ofRow: selected)))
        #expect(workspace.inbox.selectedIndex == 0)
    }

    @Test func filingAndUndoUpdateRetainedRowsInPlaceWithReduceMotion() throws {
        let app = TestWindow(reduceMotion: true)
        defer { app.close() }
        app.window.activate()
        try app.focus(ConversationTable.self)
        let table = try #require(app.table)
        let first = try app.row(0)
        let second = try app.row(1)
        try app.press("e", 14)
        #expect(table.numberOfRows == 11)
        #expect(table.view(atColumn: 0, row: 0, makeIfNecessary: false) === first)
        #expect(first.rootView.thread.id == 2)
        #expect(first.rootView.selected)
        #expect(first.rootView.selection == .emphasized)
        #expect(second.rootView.thread.id == 3)
        #expect(!second.rootView.selected)
        try app.press("z", 6, .command)
        #expect(table.numberOfRows == 12)
        #expect(first.rootView.thread.id == 1)
        #expect(first.rootView.selection == .emphasized)
        #expect(second.rootView.thread.id == 2)
        #expect(second.rootView.selection == .ordinary)
        #expect(table.selectedRow == 0)
        #expect(app.window.firstResponder === table)
    }

    @Test func matchingRowCountsRefreshContentAndEmptyResultsClearSelection() throws {
        _ = NSApplication.shared
        let threads = SampleMail.work(count: 20)
        func list(_ rows: [MailThread]) -> InboxList {
            InboxList(
                threads: rows, selectedIndex: rows.indices.first,
                onSelect: { _ in Issue.record("Unexpected selection") })
        }
        let host = NSHostingView(rootView: list(Array(threads.prefix(2))))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSHostingView<InboxRow>)
        host.rootView = list(Array(threads.suffix(2)))
        host.layoutSubtreeIfNeeded()
        #expect(cell.rootView.thread == threads[18])
        host.rootView = list([threads[18]])
        host.layoutSubtreeIfNeeded()
        host.rootView = list([])
        host.layoutSubtreeIfNeeded()
        #expect(table.numberOfRows == 0)
        #expect(table.selectedRow == -1)
        host.rootView = list([threads[19]])
        host.layoutSubtreeIfNeeded()
        #expect(table.numberOfRows == 1)
        #expect(table.selectedRow == 0)
    }

    @Test func switchingSpacesRestoresTheViewportEvenWhenSelectionIsOffscreen() throws {
        _ = NSApplication.shared
        let workspace = Workspace(threads: SampleMail.work(count: 500))
        let work = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 0, onSelect: workspace.select, space: .work)
        let personal = InboxList(
            threads: SampleMail.inbox(count: 1), selectedIndex: 0, onSelect: workspace.select, space: .personal)
        let host = NSHostingView(rootView: work)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host))
        table.scroll(NSPoint(x: 0, y: 4_300))
        #expect(table.visibleRect.minY == 4_300)
        host.rootView = personal
        host.layoutSubtreeIfNeeded()
        #expect(table.visibleRect.minY == 0)
        host.rootView = work
        host.layoutSubtreeIfNeeded()
        #expect(table.visibleRect.minY == 4_300)
        #expect(table.selectedRow == 0)
    }

    @Test func reselectingTheOnlyRowFoldsNewMailWithoutDiscardingIt() throws {
        _ = NSApplication.shared
        let workspace = Workspace()
        workspace.run(.space(.personal))
        workspace.run(.compose)
        let draft = try #require(workspace.editor)
        draft.draft.body = "A note"
        let list = InboxList(
            threads: workspace.inbox.threads, selectedIndex: 0, onSelect: workspace.select, space: .personal)
        let host = NSHostingView(rootView: list)
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        host.layoutSubtreeIfNeeded()
        let table = try #require(inboxTable(in: host) as? ConversationTable)
        #expect(table.selectedRow == 0)
        table.onReselect?()
        #expect(workspace.editor == nil)
        #expect(workspace.folded === draft)
    }

    @Test func focusAndActivationRefreshRowsInPlace() throws {
        let app = try ListWindow(rows: 40, selected: 1)
        defer { app.close() }
        let cell = try app.row(1)
        let height = app.table.rowHeight
        app.table.scroll(NSPoint(x: 0, y: 30))
        #expect(cell.rootView.selection == .unemphasized)
        app.window.makeFirstResponder(app.table)
        #expect(cell.rootView.selection == .unemphasized)
        app.window.activate()
        #expect(cell.rootView.selection == .emphasized)
        app.window.makeFirstResponder(app.field)
        #expect(cell.rootView.selection == .unemphasized)
        app.window.makeFirstResponder(app.table)
        #expect(cell.rootView.selection == .emphasized)
        app.window.deactivate()
        #expect(cell.rootView.selection == .unemphasized)
        app.window.activate()
        #expect(cell.rootView.selection == .emphasized)
        #expect(try app.row(1) === cell)
        #expect(app.selectedRows == [1])
        #expect(app.table.rowHeight == height)
        #expect(app.table.visibleRect.minY == 30)
        #expect(!app.window.isOnScreen)
    }

    @Test func movingTheSelectionHandsEmphasisToTheNextRow() throws {
        let app = try ListWindow(rows: 40, selected: 0)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        app.show(selected: 1)
        #expect(app.selectedRows == [1])
        #expect(try app.row(0).rootView.selection == .ordinary)
        #expect(try app.row(1).rootView.selection == .emphasized)
        app.window.makeFirstResponder(app.field)
        app.show(selected: 2)
        #expect(app.selectedRows == [2])
        #expect(try app.row(2).rootView.selection == .unemphasized)
    }

    @Test func reusedRowsShowTheFocusTheyReturnTo() throws {
        let app = try ListWindow(rows: 500, selected: 0)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        #expect(try app.row(0).rootView.selection == .emphasized)
        let original = app.rowViews
        app.scroll(to: 20_000)
        try #require(app.table.rowView(atRow: 0, makeIfNecessary: false) == nil)
        #expect(!app.rowViews.isDisjoint(with: original))
        #expect(app.selectedRows.isEmpty)
        app.window.makeFirstResponder(app.field)
        app.scroll(to: 0)
        #expect(try app.row(0).rootView.selection == .unemphasized)
        #expect(app.selectedRows == [0])
        app.scroll(to: 20_000)
        app.window.makeFirstResponder(app.table)
        app.scroll(to: 0)
        #expect(try app.row(0).rootView.selection == .emphasized)
        #expect(app.selectedRows == [0])
    }

    @Test func selectionBeforeTheCellReachesTheCell() throws {
        let app = try ListWindow(rows: 500, selected: 0)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        app.table.selectRowIndexes(IndexSet(integer: 400), byExtendingSelection: false)
        try #require(app.table.view(atColumn: 0, row: 400, makeIfNecessary: false) == nil)
        #expect(app.workspace.inbox.selectedIndex == 400)
        #expect(try app.row(400).rootView.selection == .emphasized)
        #expect(try app.row(399).rootView.selection == .ordinary)
        #expect(try app.row(0).rootView.selection == .ordinary)
    }

    @Test func switchingSpacesKeepsSelectionStateWithTheRow() async throws {
        let app = try ListWindow(rows: 40, selected: 0)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        app.show(selected: 3, space: .personal)
        try await app.reloadedRows()
        #expect(app.selectedRows == [3])
        #expect(try app.row(3).rootView.selection == .emphasized)
        app.window.makeFirstResponder(app.field)
        app.show(selected: 0)
        try await app.reloadedRows()
        #expect(app.selectedRows == [0])
        #expect(try app.row(0).rootView.selection == .unemphasized)
        #expect(try app.row(3).rootView.selection == .ordinary)
    }

    @Test func changingAppearanceRedrawsTheSelectedRowInPlace() throws {
        let app = try ListWindow(rows: 500, selected: 100)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        app.scroll(to: app.table.rect(ofRow: 100).minY - 100)
        let cell = try app.row(100)
        let viewport = app.table.visibleRect
        let height = app.table.rowHeight
        func fill(_ appearance: NSAppearance.Name) throws -> Pixel {
            app.window.appearance = NSAppearance(named: appearance)
            app.layout()
            return try pixel(in: cell, at: 10)
        }
        let focused = try [NSAppearance.Name.aqua, .darkAqua].map(fill)
        #expect(cell.rootView.selection == .emphasized)
        app.window.makeFirstResponder(app.field)
        let unfocused = try [NSAppearance.Name.aqua, .darkAqua].map(fill)
        #expect(unfocused[0].brightness > unfocused[1].brightness)
        #expect(zip(focused, unfocused).allSatisfy { $0.alpha == 255 && $1.alpha == 255 && $0 != $1 })
        #expect(cell.rootView.selection == .unemphasized)
        #expect(try app.row(100) === cell)
        #expect(app.table.selectedRow == 100)
        #expect(app.table.visibleRect == viewport)
        #expect(app.table.rowHeight == height)
    }

    @Test(arguments: PaletteVariant.all, [false, true])
    func eachSelectionDrawsItsOwnFillAndOutline(variant: PaletteVariant, withoutColor: Bool) throws {
        let app = try ListWindow(rows: 1, selected: 0)
        defer { app.close() }
        app.window.appearance = NSAppearance(named: variant.scheme == .dark ? .darkAqua : .aqua)
        let thread = try app.row(0).rootView.thread
        let colors = try RowSelection.allCases.map { selection in
            let row = NSHostingView(
                rootView: InboxRow(thread: thread, theme: MailTheme(density: .comfortable), selection: selection)
                    .environment(\._colorSchemeContrast, variant.contrast)
                    .environment(\._accessibilityDifferentiateWithoutColor, withoutColor))
            app.window.contentView = row
            row.frame = NSRect(x: 0, y: 0, width: 360, height: row.fittingSize.height)
            row.layoutSubtreeIfNeeded()
            return (edge: try pixel(in: row, at: 6.5), fill: try pixel(in: row, at: 10))
        }
        #expect(colors.map { $0.fill.alpha > 0 } == [false, true, true])
        #expect(colors.map { $0.edge.alpha > 0 } == [false, true, true])
        #expect(Set(colors.map(\.fill)).count == 3)
        let outlined = withoutColor || variant.contrast == .increased
        #expect(colors.dropFirst().allSatisfy { ($0.fill != $0.edge) == outlined })
    }

    @Test(arguments: [ColorScheme.light, .dark], AccessibilityCue.allCases)
    fileprivate func theTableOutlinesItsSelectionOnlyWhileAskedTo(scheme: ColorScheme, cue: AccessibilityCue) throws {
        let app = try ListWindow(rows: 40, selected: 1, scheme: scheme)
        defer { app.close() }
        let cell = try app.row(1)
        app.window.activate()
        for (responder, selection) in [(app.table as NSView, RowSelection.emphasized), (app.field, .unemphasized)] {
            app.window.makeFirstResponder(responder)
            app.show(selected: 1)
            let plain = try app.picture(of: 1)
            #expect(plain.edge == plain.fill)
            for _ in 0..<2 {
                app.show(selected: 1, cues: [cue])
                let outlined = try app.picture(of: 1)
                #expect(outlined.edge.contrast(with: outlined.list) >= 3)
                #expect(outlined.edge != outlined.fill)
                #expect(outlined.list == plain.list)
                if cue == .contrast && selection == .emphasized {
                    #expect(outlined.sender.contrast(with: outlined.fill) >= 7)
                    #expect(outlined.preview.contrast(with: outlined.fill) >= 7)
                } else {
                    #expect(outlined.fill == plain.fill)
                }
                app.show(selected: 1)
                #expect(try app.picture(of: 1) == plain)
            }
            #expect(cell.rootView.selection == selection)
        }
        #expect(try app.row(1) === cell)
        #expect(app.selectedRows == [1])
    }

    @Test(arguments: [ColorScheme.light, .dark], AccessibilityCue.allCases)
    fileprivate func reusedRowsFollowTheCurrentOutlineSetting(scheme: ColorScheme, cue: AccessibilityCue) throws {
        let app = try ListWindow(rows: 500, selected: 0, scheme: scheme)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        app.show(selected: 0)
        let plain = try app.picture(of: 0)
        let original = app.rowViews
        for cues in [[cue], []] as [Set<AccessibilityCue>] {
            app.scroll(to: 20_000)
            try #require(app.table.rowView(atRow: 0, makeIfNecessary: false) == nil)
            #expect(!app.rowViews.isDisjoint(with: original))
            app.show(selected: 0, cues: cues)
            app.scroll(to: 0)
            let returned = try app.picture(of: 0)
            #expect((returned.edge != returned.fill) == !cues.isEmpty)
            #expect((returned == plain) == cues.isEmpty)
        }
    }

    @Test(arguments: PaletteVariant.all)
    func theSelectionStandsOutFromTheListInTheTable(variant: PaletteVariant) throws {
        let app = try ListWindow(rows: 8, selected: 1, scheme: variant.scheme)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        let increased = variant.contrast == .increased
        app.show(selected: 1, cues: increased ? [.contrast] : [])
        let row = try app.picture(of: 1)
        #expect(row.list == (variant.scheme == .dark ? SampledColor(gray: 30) : SampledColor(gray: 255)))
        for list in variant.scheme == .dark ? row.list.withAndWithoutWallpaperTint : [row.list] {
            #expect(row.edge.contrast(with: list) >= 3, "\(row.edge) on \(list)")
        }
        #expect(row.sender.contrast(with: row.fill) >= (increased ? 7 : 4.5))
        #expect(row.preview.contrast(with: row.fill) >= (increased ? 7 : 4.5))
        app.window.makeFirstResponder(app.field)
        app.show(selected: 1, cues: increased ? [.contrast] : [])
        #expect(try app.picture(of: 1).fill.colorfulness <= 2)
    }

    @Test(arguments: Density.allCases)
    func rowHeightIgnoresSelection(density: Density) throws {
        let app = try ListWindow(rows: 500, selected: 100)
        defer { app.close() }
        app.window.activate()
        app.window.makeFirstResponder(app.table)
        app.scroll(to: app.table.rect(ofRow: 100).minY - 100)
        app.show(selected: 100, density: density)
        let thread = try app.row(100).rootView.thread
        let heights = RowSelection.allCases.map { selection in
            let row = InboxRow(thread: thread, theme: MailTheme(density: density), selection: selection)
            return NSHostingView(rootView: row).fittingSize.height.rounded(.up)
        }
        #expect(Set(heights) == [app.table.rowHeight])
        #expect(app.table.rect(ofRow: 100).minY - app.table.visibleRect.minY == 100)
        #expect(try app.row(100).rootView.selection == .emphasized)
        app.window.makeFirstResponder(app.field)
        app.show(selected: 100, density: density == .compact ? .comfortable : .compact)
        app.show(selected: 100, density: density)
        #expect(Set(heights) == [app.table.rowHeight])
        #expect(app.table.rect(ofRow: 100).minY - app.table.visibleRect.minY == 100)
        #expect(try app.row(100).rootView.selection == .unemphasized)
    }

    @Test(arguments: Density.allCases, NeutralStyle.allCases)
    func changingThePaletteRecolorsRowsInPlace(density: Density, neutrals: NeutralStyle) throws {
        let app = try ListWindow(rows: 500, selected: 100)
        defer { app.close() }
        let system = PaletteTable.system()
        let palettes: [SeedPalette?] =
            [SRGB(red: 0.5, green: 0.55, blue: 0.46), SRGB(red: 1.0, green: 0.9, blue: 0)].map { seed in
                SeedPalette(seed: seed, neutrals: neutrals, system: system)
            } + [nil]
        app.window.activate()
        app.show(selected: 100, density: density)
        app.window.makeFirstResponder(app.table)
        app.scroll(to: app.table.rect(ofRow: 100).minY - 131)
        let cell = try app.row(100)
        let rows = app.rowViews
        let viewport = app.table.visibleRect
        let height = app.table.rowHeight
        let original = try image(of: cell)
        let images = try palettes.map { palette in
            app.show(selected: 100, density: density, palette: palette)
            #expect(app.rowViews == rows)
            #expect(try app.row(100) === cell)
            #expect(try [99, 100, 101].allSatisfy { try app.row($0).rootView.theme.palette == palette })
            #expect(cell.rootView.selection == .emphasized)
            #expect(app.selectedRows == [100])
            #expect(app.table.rowHeight == height)
            #expect(app.table.visibleRect == viewport)
            #expect(app.window.firstResponder === app.table)
            return try image(of: cell)
        }
        #expect(images[2] == original)
        #expect(Set(images).count == 3)
        #expect(app.workspace.inbox.selectedIndex == 0)
    }

    @Test func changingThePaletteNeitherMeasuresNorRevealsTheSelection() throws {
        let app = try ListWindow(rows: 500, selected: 0)
        defer { app.close() }
        app.table.rowHeight = 61
        app.scroll(to: 9_000)
        let palette = SeedPalette(seed: SRGB(red: 1.0, green: 0.9, blue: 0), neutrals: .tinted, system: .system())
        for next in [palette, nil] {
            app.show(selected: 0, palette: next)
            #expect(app.table.rowHeight == 61)
            #expect(app.table.visibleRect.minY == 9_000)
            #expect(app.table.selectedRow == 0)
        }
        app.show(selected: 0, density: .compact, palette: palette)
        let compact = app.table.rowHeight
        app.show(selected: 0, density: .comfortable, palette: palette)
        #expect(compact < app.table.rowHeight)
    }

    @Test func selectionIsPartOfRowEquality() throws {
        let thread = try #require(SampleMail.inbox(count: 1).first)
        let rows = RowSelection.allCases.map { selection in
            InboxRow(thread: thread, theme: MailTheme(density: .comfortable), selection: selection)
        }
        #expect(rows.map(\.selected) == [false, true, true])
        #expect(rows.map { row in rows.count { $0 == row } } == [1, 1, 1])
    }

    @Test func accessibilitySettingsAddAnOutline() {
        func width(
            _ selection: RowSelection = .emphasized, _ contrast: ColorSchemeContrast = .standard,
            differentiate: Bool = false
        ) -> CGFloat? {
            SelectionHighlight.outlineWidth(selection, contrast: contrast, differentiateWithoutColor: differentiate)
        }
        #expect(width() == nil)
        #expect(width(.unemphasized) == nil)
        #expect(width(.emphasized, .increased) == 1)
        #expect(width(.unemphasized, .increased) == 1)
        #expect(width(differentiate: true) == 2)
        #expect(width(.unemphasized, differentiate: true) == 1)
        #expect(width(.emphasized, .increased, differentiate: true) == 2)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func aSuggestionStaysReadableOnTheSelectedRow(appearance: NSAppearance.Name) throws {
        let ink = MailColors().inboxRow(.emphasized).detail
        let surface = OffscreenSurface(
            HStack(spacing: 0) {
                JevIndicator(style: ink).frame(width: 40, height: 40)
                Rectangle().fill(ink).frame(width: 40, height: 40)
            }
            .background(MailColors().inboxRow(.emphasized).fill),
            size: CGSize(width: 80, height: 40), dark: appearance == .darkAqua)
        defer { surface.close() }
        let image = try surface.image()
        let fill = image.color(at: CGPoint(x: 2, y: 2))
        let symbol = image.strongestColor(in: CGRect(x: 8, y: 8, width: 24, height: 24), on: fill)
        #expect(symbol.contrast(with: fill) >= 3)
        #expect(!symbol.differs(from: image.color(at: CGPoint(x: 60, y: 20)), by: 12))
    }

    @Test func theDividerAboveTheSelectionFollowsIt() throws {
        let app = try ListWindow(rows: 8, selected: 3)
        defer { app.close() }
        func rowsAboveSelection() throws -> [Int] {
            try (0..<8).filter { try app.row($0).rootView.aboveSelection }
        }
        #expect(try rowsAboveSelection() == [2])
        app.show(selected: 5)
        #expect(try rowsAboveSelection() == [4])
        app.show(selected: 5, density: .compact)
        #expect(try rowsAboveSelection() == [4])
        app.show(selected: 0)
        #expect(try rowsAboveSelection().isEmpty)
    }

    private struct Pixel: Hashable {
        let color: [Int]
        let alpha: Int

        var brightness: Int { color.reduce(0, +) }
    }

    private func image(of view: NSView) throws -> Data {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }

    private func pixel(in view: NSView, at edge: CGFloat) throws -> Pixel {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.samplesPerPixel == 4)
        try #require(!bitmap.bitmapFormat.contains(.alphaFirst))
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var samples = [Int](repeating: 0, count: 4)
        bitmap.getPixel(&samples, atX: Int(edge * scale), y: bitmap.pixelsHigh / 2)
        return Pixel(color: Array(samples.prefix(3)), alpha: samples[3])
    }

    private func inboxTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.inboxTable(in: $0) }.first
    }
}

private enum AccessibilityCue: CaseIterable {
    case contrast, differentiateWithoutColor
}

private struct RowSample: Equatable {
    let list: SampledColor
    let edge: SampledColor
    let fill: SampledColor
    let sender: SampledColor
    let preview: SampledColor
}

extension SampledColor {
    fileprivate init(gray: Int) { self.init(red: gray, green: gray, blue: gray) }

    private func tinted(by wallpaper: Self) -> Self {
        func blend(_ list: Int, _ tint: Int) -> Int { Int((Double(list) * 0.9 + Double(tint) * 0.1).rounded()) }
        return Self(
            red: blend(red, wallpaper.red), green: blend(green, wallpaper.green), blue: blend(blue, wallpaper.blue))
    }

    fileprivate var withAndWithoutWallpaperTint: [Self] {
        let captured = [
            Self(red: 60, green: 90, blue: 120), Self(red: 50, green: 100, blue: 120),
            Self(red: 50, green: 100, blue: 140), Self(red: 80, green: 110, blue: 150),
        ]
        let lightestSupported = Self(gray: 130)
        return [self] + (captured + [lightestSupported]).map(tinted(by:))
    }
}

@MainActor
private final class ListWindow {
    private struct Root: View {
        let list: InboxList
        let density: Density
        let palette: SeedPalette?
        let cues: Set<AccessibilityCue>

        var body: some View {
            list.environment(\.mailTheme, MailTheme(density: density, palette: palette))
                .environment(\._colorSchemeContrast, cues.contains(.contrast) ? .increased : .standard)
                .environment(
                    \._accessibilityDifferentiateWithoutColor, cues.contains(.differentiateWithoutColor))
        }
    }

    let window = KeyTestWindow(
        contentRect: NSRect(x: 0, y: 0, width: 560, height: 620), styleMask: .titled, backing: .buffered, defer: false)
    let field = NSTextView(frame: NSRect(x: 360, y: 0, width: 200, height: 620))
    let table: ConversationTable
    private let host: NSHostingView<Root>
    let workspace: Workspace

    init(rows: Int, selected: Int, scheme: ColorScheme? = nil) throws {
        _ = NSApplication.shared
        workspace = Workspace(threads: SampleMail.inbox(count: rows))
        host = NSHostingView(rootView: Self.root(workspace, selected: selected))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 620)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.scale = 2
        window.appearance = scheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        window.contentView?.addSubview(host)
        window.contentView?.addSubview(field)
        host.layoutSubtreeIfNeeded()
        func find(in view: NSView) -> ConversationTable? {
            view as? ConversationTable ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        table = try #require(find(in: host))
    }

    var rowViews: Set<NSTableRowView> {
        var views: Set<NSTableRowView> = []
        table.enumerateAvailableRowViews { view, _ in views.insert(view) }
        return views
    }

    var selectedRows: [Int] {
        rowViews.map { table.row(for: $0) }.sorted().filter { row in
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSHostingView<InboxRow>
            return cell?.rootView.selected == true
        }
    }

    func row(_ index: Int) throws -> NSHostingView<InboxRow> {
        try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true) as? NSHostingView<InboxRow>)
    }

    func show(
        selected: Int, space: MailSpace = .work, density: Density = .comfortable, palette: SeedPalette? = nil,
        cues: Set<AccessibilityCue> = []
    ) {
        host.rootView = Self.root(
            workspace, selected: selected, space: space, density: density, palette: palette, cues: cues)
        layout()
    }

    func picture(of row: Int) throws -> RowSample {
        let image = try SurfaceImage(host)
        let frame = host.convert(table.rect(ofRow: row), from: table)
        let top = host.isFlipped ? frame.minY : host.bounds.height - frame.maxY
        let middle = top + frame.height / 2
        let fill = image.color(at: CGPoint(x: 10, y: middle))
        func text(from start: CGFloat, height: CGFloat) -> SampledColor {
            image.strongestColor(in: CGRect(x: 28, y: top + start, width: 120, height: height), on: fill)
        }
        return RowSample(
            list: image.color(at: CGPoint(x: 2, y: middle)), edge: image.color(at: CGPoint(x: 6.5, y: middle)),
            fill: fill, sender: text(from: 10, height: 18), preview: text(from: 50, height: 30))
    }

    func scroll(to offset: CGFloat) {
        table.scroll(NSPoint(x: 0, y: offset))
        layout()
    }

    func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }

    func reloadedRows() async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while rowViews.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!rowViews.isEmpty)
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private static func root(
        _ workspace: Workspace, selected: Int, space: MailSpace = .work, density: Density = .comfortable,
        palette: SeedPalette? = nil, cues: Set<AccessibilityCue> = []
    ) -> Root {
        Root(
            list: InboxList(
                threads: workspace.inbox.threads, selectedIndex: selected, onSelect: workspace.select, space: space),
            density: density, palette: palette, cues: cues)
    }
}
