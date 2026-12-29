import SwiftUI
import Testing

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized, .enabled { await NSApplication.shared.isFullKeyboardAccessEnabled })
struct ReaderCategoryFocusTests {
    private static let longName = "Reservation changes and upcoming international journeys"

    @Test(arguments: [false, true])
    func theRingFitsEachNewNameWhileTheMenuKeepsFocus(dark: Bool) async throws {
        let app = try await CategoryWindow("Travel", others: [Self.longName], dark: dark)
        defer { app.close() }
        let resting = try app.category.frame
        try await app.tabToCategory()
        #expect(try app.category.frame == resting)
        try app.checkRing()

        var widths = [resting.width]
        for name in ["Projects", Self.longName, nil, "Travel"] {
            try await app.assign(name)
            let category = try app.category
            #expect(category.isFocused)
            #expect(category.role == .menuButton && category.text == name ?? "Uncategorized")
            #expect(category.frame.maxX == resting.maxX)
            try app.checkRing()
            widths.append(category.frame.width)
        }
        #expect(widths[3] < widths[0] && widths[0] < widths[1] && widths[1] < widths[2])
        #expect(try app.category.frame == resting)
    }

    @Test func onlyTheFocusedMenuInAKeyWindowHasARing() async throws {
        let app = try await CategoryWindow("Travel")
        defer { app.close() }
        #expect(try !app.showsRing)
        try await app.tabToCategory()
        #expect(try app.showsRing)

        app.window.deactivate()
        await app.settle()
        #expect(try !app.showsRing)
        app.window.activate()
        await app.settle()
        #expect(try app.category.isFocused && app.showsRing)

        try await app.press(.tab)
        #expect(try !app.category.isFocused && !app.showsRing)
    }

    @Test func tabContinuesFromTheMenuAfterItsNameChanges() async throws {
        let app = try await CategoryWindow("Travel", others: [Self.longName])
        defer { app.close() }
        try await app.tabToCategory()
        for name in ["Projects", Self.longName] { try await app.assign(name) }
        for key in [CategoryWindow.Key.tab, .tab, .backtab] {
            try await app.press(key)
            #expect(try !app.category.isFocused && !app.showsRing)
        }
        try await app.press(.backtab)
        #expect(try app.category.isFocused)
        try app.checkRing()
    }

    @Test func theCountHasARingOnTheFirstTabFromCategory() async throws {
        let app = try await CategoryWindow("Travel")
        defer { app.close() }
        try await app.tabToCategory()
        try app.checkRing()
        try await app.press(.tab)
        try await app.checkCount()
        try await app.press(.tab)
        try await app.press(.backtab)
        try await app.checkCount()
    }

    @Test func aNameAssignedElsewhereFitsWhenTabArrives() async throws {
        let app = try await CategoryWindow("Travel")
        defer { app.close() }
        try await app.assign("Projects")
        #expect(try !app.showsRing)
        try await app.tabToCategory()
        try app.checkRing()
    }
}

@MainActor
private final class CategoryWindow {
    enum Key { case tab, backtab }

    private static let ringWidth: CGFloat = 3.5
    private static let ringGap: CGFloat = 2

    private let app = TestWindow(accessibility: true)
    private let thread: MailThread.ID

    var window: KeyTestWindow { app.window }
    private var host: NSView { app.host }

    init(_ category: String, others: [String] = [], dark: Bool = false) async throws {
        thread = try #require(app.workspace.inbox.selected?.id)
        for name in others { try app.workspace.saveCategory(name, appearance: .suggested(for: category)) }
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.activate()
        try await assign(category)
    }

    var category: SheetControl {
        get throws {
            let trailing = CGPoint(x: host.bounds.maxX - 28 - 12, y: 91)
            let point = window.convertPoint(toScreen: host.convert(trailing, to: nil))
            let controls = sequence(first: host.hitTest(trailing), next: { $0?.superview }).lazy
                .prefix { $0 != nil }
                .compactMap { ($0?.accessibilityHitTest(point) as? NSObject).map(SheetControl.init) }
            return try #require(controls.first { $0.name == "Category" }, "The category is missing")
        }
    }

    func assign(_ name: String?) async throws {
        app.workspace.categorize(thread: thread, as: name)
        await settle()
    }

    func tabToCategory() async throws {
        try app.focus(ConversationTable.self)
        for _ in 0..<20 {
            try await press(.tab)
            if try category.isFocused { return }
        }
        Issue.record("Tab didn’t reach the category")
    }

    func press(_ key: Key) async throws {
        let characters = key == .tab ? "\t" : "\u{19}"
        try window.sendReaderKey(app.keyDown(characters, 48, key == .tab ? [] : .shift))
        await settle()
    }

    var showsRing: Bool {
        get throws {
            let shown = try rendering()
            let top = CGPoint(x: shown.menu.midX, y: shown.menu.minY - Self.ringGap - Self.ringWidth / 2)
            return shown.image.color(at: top).differs(from: shown.page, by: 24)
        }
    }

    func checkRing(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let shown = try rendering()
        let (image, page, frame) = (shown.image, shown.page, shown.menu)
        func painted(_ area: CGRect) -> Bool { image.strongestColor(in: area, on: page).differs(from: page, by: 24) }
        let inner = frame.insetBy(dx: -Self.ringGap, dy: -Self.ringGap)
        let outer = inner.insetBy(dx: -Self.ringWidth, dy: -Self.ringWidth)
        let middle = Self.ringWidth / 2
        let along = stride(from: outer.minX + 14, through: outer.maxX - 14, by: 2)
            .flatMap { [CGPoint(x: $0, y: outer.minY + middle), CGPoint(x: $0, y: outer.maxY - middle)] }
        let beside = stride(from: outer.minY + 14, through: outer.maxY - 14, by: 2)
            .flatMap { [CGPoint(x: outer.minX + middle, y: $0), CGPoint(x: outer.maxX - middle, y: $0)] }
        let gaps = (along + beside).count { !image.color(at: $0).differs(from: page, by: 24) }
        #expect(gaps == 0, "The ring has gaps around \(frame)", sourceLocation: sourceLocation)

        let top = frame.midY - 4
        let strips = [
            ("before", CGRect(x: outer.minX - 2, y: top, width: 1.5, height: 8)),
            ("leading", CGRect(x: inner.minX + 0.5, y: top, width: 1.5, height: 8)),
            ("trailing", CGRect(x: inner.maxX - 2, y: top, width: 1.5, height: 8)),
            ("after", CGRect(x: outer.maxX + 0.5, y: top, width: 20, height: 8)),
        ]
        let marks = strips.filter { painted($0.1) }.map(\.0)
        #expect(marks.isEmpty, "Ink beside the ring at \(marks) around \(frame)", sourceLocation: sourceLocation)

        let stale = nativeRings(in: host).filter { $0.intersects(frame) }
        #expect(stale.isEmpty, "A second ring at \(stale)", sourceLocation: sourceLocation)
    }

    func checkCount() async throws {
        let count = try host.historyButton("6 earlier messages")
        #expect(count.control.isFocused)
        #expect(try !showsRing)
        let area = count.frame
        func fits() throws -> Bool {
            let image = try SurfaceImage(host)
            let paper = image.color(at: CGPoint(x: area.midX, y: area.minY - 4))
            return [area.minX, area.maxX].allSatisfy { edge in
                let line = CGRect(x: edge - 1, y: area.midY - 3, width: 2, height: 6)
                return image.strongestColor(in: line, on: paper).differs(from: paper, by: 24)
            }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while try !fits() && ContinuousClock.now < deadline { await settle() }
        #expect(try fits())
    }

    func settle() async {
        for _ in 0..<4 {
            await Task.yield()
            RunLoop.letSwiftUIApplyPendingState()
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
    }

    func close() { app.close() }

    @MainActor
    private struct Rendering {
        let image: SurfaceImage
        let menu: CGRect
        var page: SampledColor { image.color(at: CGPoint(x: menu.midX, y: menu.minY - 12)) }
    }

    private func rendering() throws -> Rendering {
        let menu = host.convert(window.convertFromScreen(try category.frame), from: nil)
        return Rendering(image: try SurfaceImage(host), menu: menu)
    }

    private func nativeRings(in view: NSView) -> [CGRect] {
        let mask = view.focusRingMaskBounds
        let own = mask.isEmpty || !view.subviews.isEmpty ? [] : [host.convert(mask, from: view)]
        return own + view.subviews.flatMap(nativeRings)
    }
}

extension NSApplication {
    @objc fileprivate var readerKeyWindow: NSWindow? { KeyTestWindow.testKeyWindow }
}

extension KeyTestWindow {
    fileprivate static weak var testKeyWindow: KeyTestWindow?

    func sendReaderKey(_ event: NSEvent) throws {
        guard event.type == .keyDown, event.keyCode == 48 else { return sendEvent(event) }
        try #require(Self.testKeyWindow == nil)
        let actual = try #require(
            class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow)))
        let simulated = try #require(
            class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.readerKeyWindow)))
        Self.testKeyWindow = self
        method_exchangeImplementations(actual, simulated)
        defer {
            method_exchangeImplementations(actual, simulated)
            Self.testKeyWindow = nil
        }
        sendEvent(event)
        RunLoop.letSwiftUIApplyPendingState()
    }
}
