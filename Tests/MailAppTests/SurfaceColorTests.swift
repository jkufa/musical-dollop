import AppKit
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct SurfaceColorTests {
    @Test(arguments: [false, true])
    func theHighlightedCommandReadsAsOneUnit(dark: Bool) async throws {
        let workspace = Workspace()
        workspace.showPalette(step: .move)
        workspace.query = "s"
        let command = try #require(workspace.paletteOptions.first)
        #expect(command.title == "Jobs")
        let surface = OffscreenSurface(
            Palette(workspace: workspace).background(.background).transaction { $0.disablesAnimations = true },
            size: CGSize(width: 600, height: 460), dark: dark)
        defer { surface.close() }
        workspace.highlight = -1
        let plain = try await surface.updatedImage()
        workspace.highlight = 0
        let highlighted = try await surface.updatedImage()

        let results = CGRect(x: 60, y: 158, width: 480, height: 90)
        let row = try #require(plain.changes(to: highlighted, in: results))
        #expect(abs(row.height - 36) <= 1)
        #expect(abs(row.width - 458) <= 1)
        let background = plain.color(at: CGPoint(x: row.minX + 6, y: row.midY))
        let fill = highlighted.color(at: CGPoint(x: row.minX + 6, y: row.midY))
        let outline = highlighted.color(at: CGPoint(x: row.minX, y: row.midY))
        #expect(fill.differs(from: background))
        #expect(outline.contrast(with: fill) >= 3)

        let hint = CGRect(x: row.maxX - 34, y: row.minY + 6, width: 28, height: 24)
        #expect(highlighted.strongestColor(in: hint, on: fill).contrast(with: fill) >= 4.5)
        let name = CGRect(x: row.minX + 36, y: row.minY + 6, width: 120, height: 24)
        let ordinaryName = plain.strongestColor(in: name, on: background)
        let highlightedName = highlighted.strongestColor(in: name, on: fill)
        #expect(ordinaryName.contrast(with: background) >= 4.5)
        #expect(highlightedName.contrast(with: fill) >= 4.5)
        #expect(ordinaryName.colorfulness > highlightedName.colorfulness * 2)
    }

    @Test(arguments: [false, true])
    func mailboxesAndCategoriesShareAQuietSidebarSelection(dark: Bool) throws {
        let app = TestWindow()
        defer { app.close() }
        app.workspace.choose(.inbox)
        let mailbox = try sidebarSelection(in: app, dark: dark)
        app.workspace.chooseCategory("Jobs")
        let category = try sidebarSelection(in: app, dark: dark)
        #expect(category.fill == mailbox.fill)
        #expect(category.outline == mailbox.outline)
        #expect(abs(mailbox.height - 31) <= 1)
        #expect(abs(category.height - 31) <= 1)
        #expect(mailbox.fill.colorfulness <= 4)
        let increased = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        #expect((mailbox.outline != mailbox.fill) == increased)
    }

    @Test(arguments: [false, true], [ColorSchemeContrast.standard, .increased])
    func categoryTintsMeetTextContrastOnTheReaderAndPalette(dark: Bool, contrast: ColorSchemeContrast) throws {
        let side: CGFloat = 20
        let swatches = VStack(spacing: 0) {
            ForEach([false, true], id: \.self) { palette in
                HStack(spacing: 0) {
                    Color.clear.frame(width: side, height: side)
                    ForEach(CategoryColor.allCases, id: \.self) { color in
                        Rectangle().fill(color.label.color(for: contrast)).frame(width: side, height: side)
                    }
                }
                .background {
                    if palette { Rectangle().fill(.regularMaterial).background(.black.opacity(0.16)) }
                }
                .background(.background)
            }
        }
        let size = CGSize(width: side * CGFloat(CategoryColor.allCases.count + 1), height: side * 2)
        let surface = OffscreenSurface(swatches, size: size, dark: dark)
        defer { surface.close() }
        let image = try surface.image()
        for middle in [side / 2, side * 1.5] {
            let background = image.color(at: CGPoint(x: side / 2, y: middle))
            for (index, color) in CategoryColor.allCases.enumerated() {
                let label = image.color(at: CGPoint(x: side * (CGFloat(index) + 1.5), y: middle))
                #expect(label.contrast(with: background) >= (contrast == .increased ? 7 : 4.5), "\(color.rawValue)")
            }
        }
    }

    @Test(arguments: [false, true])
    func suggestedCategoryUsesTheRowForegroundOnlyWhenHighlighted(dark: Bool) throws {
        func text(highlighted: Bool) throws -> SampledColor {
            let appearance = CategoryAppearance.suggested(for: "Travel")
            let label = CategoryLabel(name: "Travel", appearance: appearance, highlighted: highlighted)
            let surface = OffscreenSurface(
                Text("Categorize as \(label.text)").font(.title2).fixedSize()
                    .frame(width: 260, height: 40, alignment: .trailing).background(.background),
                size: CGSize(width: 260, height: 40), dark: dark)
            defer { surface.close() }
            let image = try surface.image()
            let background = image.color(at: CGPoint(x: 2, y: 20))
            return image.strongestColor(in: CGRect(x: 210, y: 6, width: 50, height: 28), on: background)
        }
        let ordinary = try text(highlighted: false)
        let highlighted = try text(highlighted: true)
        #expect(ordinary.colorfulness > 40)
        #expect(highlighted.colorfulness <= 8)
    }

    @Test(arguments: [false, true])
    func problemsPairARedSymbolWithPrimaryText(dark: Bool) throws {
        func footer(isError: Bool) throws -> SampledProblem {
            let page = SetupPage(title: "", detail: "", status: "Try again.", isError: isError) {
                EmptyView()
            } actions: {
                EmptyView()
            }
            let surface = OffscreenSurface(
                page.background(.background), size: CGSize(width: 400, height: 240), dark: dark)
            defer { surface.close() }
            let image = try surface.image()
            let background = image.color(at: CGPoint(x: 8, y: 216))
            return SampledProblem(
                symbol: image.mostColorfulColor(in: CGRect(x: 22, y: 196, width: 22, height: 40)),
                text: image.strongestColor(in: CGRect(x: 44, y: 196, width: 80, height: 40), on: background),
                background: background
            )
        }
        let problem = try footer(isError: true)
        let ordinary = try footer(isError: false)
        #expect(problem.symbol.red > problem.symbol.green + 80)
        #expect(problem.symbol.red > problem.symbol.blue + 80)
        #expect(problem.symbol.contrast(with: problem.background) >= 3)
        #expect(problem.text.colorfulness <= 8)
        #expect(problem.text.contrast(with: problem.background) >= 7)
        #expect(ordinary.symbol.colorfulness <= 8)
        #expect(
            ordinary.text.contrast(with: ordinary.background) < problem.text.contrast(with: problem.background))
    }

    private func sidebarSelection(in app: TestWindow, dark: Bool) throws -> SampledSelection {
        app.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        app.window.colorSpace = .sRGB
        app.host.needsLayout = true
        app.host.layoutSubtreeIfNeeded()
        let image = try SurfaceImage(app.host)
        let background = image.color(at: CGPoint(x: 4, y: 360))
        let column = stride(from: CGFloat(60), to: 620, by: 0.5).filter { offset in
            image.color(at: CGPoint(x: 13, y: offset)).differs(from: background)
        }
        let top = try #require(column.first)
        let bottom = try #require(column.last)
        let middle = (top + bottom) / 2
        return SampledSelection(
            fill: image.color(at: CGPoint(x: 13, y: middle)), outline: image.color(at: CGPoint(x: 8, y: middle)),
            height: bottom - top
        )
    }
}

private struct SampledProblem {
    let symbol: SampledColor
    let text: SampledColor
    let background: SampledColor
}

private struct SampledSelection {
    let fill: SampledColor
    let outline: SampledColor
    let height: CGFloat
}

struct SampledColor: Hashable {
    let red: Int
    let green: Int
    let blue: Int

    var colorfulness: Int { max(red, green, blue) - min(red, green, blue) }

    func differs(from other: Self, by tolerance: Int = 8) -> Bool {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue)) > tolerance
    }

    func contrast(with other: Self) -> Double {
        let (lighter, darker) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (lighter + 0.05) / (darker + 0.05)
    }

    private var luminance: Double {
        zip([red, green, blue], [0.2126, 0.7152, 0.0722]).map { component, weight in
            let value = Double(component) / 255
            return weight * (value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
        }
        .reduce(0, +)
    }
}

@MainActor
struct SurfaceImage {
    private let bytes: [UInt8]
    private let bytesPerRow: Int
    private let width: Int
    private let height: Int
    private let scale: CGFloat

    init(_ view: NSView, in region: CGRect? = nil) throws {
        let bounds = region ?? view.bounds
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: bounds))
        view.cacheDisplay(in: bounds, to: bitmap)
        try #require(bitmap.bitsPerPixel == 32 && bitmap.samplesPerPixel == 4 && !bitmap.isPlanar)
        try #require(!bitmap.bitmapFormat.contains(.alphaFirst))
        bytesPerRow = bitmap.bytesPerRow
        width = bitmap.pixelsWide
        height = bitmap.pixelsHigh
        bytes = Array(UnsafeBufferPointer(start: try #require(bitmap.bitmapData), count: bytesPerRow * height))
        scale = CGFloat(bitmap.pixelsWide) / bounds.width
    }

    func color(at point: CGPoint) -> SampledColor { color(x: Int(point.x * scale), y: Int(point.y * scale)) }

    func strongestColor(in area: CGRect, on background: SampledColor) -> SampledColor {
        colors(in: area).max { $0.contrast(with: background) < $1.contrast(with: background) } ?? background
    }

    func mostColorfulColor(in area: CGRect) -> SampledColor {
        colors(in: area).max { $0.colorfulness < $1.colorfulness } ?? color(at: area.origin)
    }

    func changes(to other: Self, in area: CGRect) -> CGRect? {
        let edge = CGRect(x: area.minX + 16, y: area.minY, width: 1 / scale, height: area.height)
        let rows = pixels(in: edge).filter { differs(from: other, x: $0.x, y: $0.y) }.map(\.y)
        guard let top = rows.first, let bottom = rows.last else { return nil }
        let middle = CGRect(
            x: area.minX, y: CGFloat((top + bottom) / 2) / scale, width: area.width, height: 1 / scale)
        let columns = pixels(in: middle).filter { differs(from: other, x: $0.x, y: $0.y) }.map(\.x)
        guard let left = columns.first, let right = columns.last else { return nil }
        return CGRect(
            x: CGFloat(left) / scale, y: CGFloat(top) / scale, width: CGFloat(right - left + 1) / scale,
            height: CGFloat(bottom - top + 1) / scale)
    }

    private func differs(from other: Self, x column: Int, y row: Int) -> Bool {
        color(x: column, y: row).differs(from: other.color(x: column, y: row))
    }

    private func colors(in area: CGRect) -> Set<SampledColor> { Set(pixels(in: area).map { color(x: $0.x, y: $0.y) }) }

    private func pixels(in area: CGRect) -> [(x: Int, y: Int)] {
        let columns = Int(area.minX * scale)..<min(Int(area.maxX * scale), width)
        let rows = Int(area.minY * scale)..<min(Int(area.maxY * scale), height)
        return rows.flatMap { row in columns.map { (x: $0, y: row) } }
    }

    private func color(x column: Int, y row: Int) -> SampledColor {
        let start = row * bytesPerRow + column * 4
        return SampledColor(red: Int(bytes[start]), green: Int(bytes[start + 1]), blue: Int(bytes[start + 2]))
    }
}

@MainActor
struct OffscreenSurface {
    private let window: NSWindow
    private let host: NSView

    init(_ content: some View, size: CGSize, dark: Bool) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.colorSpace = .sRGB
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    func image() throws -> SurfaceImage {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        return try SurfaceImage(host)
    }

    func updatedImage() async throws -> SurfaceImage {
        await Task.yield()
        return try image()
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
