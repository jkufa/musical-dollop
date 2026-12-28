import AppKit
import Metal
import QuartzCore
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

    @Test(arguments: MailBackdrop.allCases, PaletteVariant.all)
    func unselectedShortcutsStayReadableOverMail(backdrop: MailBackdrop, variant: PaletteVariant) throws {
        let workspace = Workspace()
        workspace.showPalette()
        let commands = workspace.paletteOptions.prefix(8).map(\.id)
        let surface = OffscreenSurface(
            Palette(workspace: workspace).transaction { $0.disablesAnimations = true }.over(backdrop, variant),
            size: CGSize(width: 600, height: 520), dark: variant.scheme == .dark)
        defer { surface.close() }
        for style in [NSScroller.Style.overlay, .legacy] {
            let list = try surface.contentArea(withScrollBars: style)
            let widthTakenFromRows =
                style == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            #expect(list == CGRect(x: 65, y: 100 + 53, width: 470 - widthTakenFromRows, height: 316))
            let image = try surface.compositedImage()
            for (index, command) in commands.enumerated() where !command.paletteHint.isEmpty {
                let row = CGRect(
                    x: list.minX + 6, y: list.minY + 6 + CGFloat(index) * 38, width: list.width - 12, height: 36)
                let hint = CGRect(x: row.maxX - 32, y: row.minY + 4, width: 20, height: 28)
                let name = CGRect(x: row.minX + 40, y: row.minY + 4, width: 30, height: 28)
                let context: Comment = "\(command) over \(backdrop), \(variant), legacy scroll bar: \(style == .legacy)"
                #expect(image.textContrast(in: hint) >= 4.5, context)
                #expect(image.textContrast(in: name) >= 4.5, context)
            }
        }
    }

    @Test(arguments: PaletteVariant.all)
    func theScrollTrackStaysInsideThePalette(variant: PaletteVariant) throws {
        let workspace = Workspace()
        workspace.showPalette()
        let surface = OffscreenSurface(
            Palette(workspace: workspace).transaction { $0.disablesAnimations = true }.over(.blue, variant),
            size: CGSize(width: 600, height: 520), dark: variant.scheme == .dark)
        defer { surface.close() }
        let list = try surface.contentArea(withScrollBars: .legacy)
        let image = try surface.compositedImage()
        let right = list.maxX + NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        let leftCorner = image.color(at: CGPoint(x: list.minX + 1, y: list.maxY - 1))
        let rightCorner = image.color(at: CGPoint(x: right - 1, y: list.maxY - 1))
        #expect(leftCorner.colorfulness > 100)
        #expect(!rightCorner.differs(from: leftCorner))
    }

    @Test(arguments: MailBackdrop.allCases, PaletteVariant.all)
    func toastActionsStayReadableInEveryAccent(backdrop: MailBackdrop, variant: PaletteVariant) throws {
        let accents: [Color] = [.accentColor, .blue, .purple, .pink, .red, .orange, .yellow, .green, .gray]
        let side: CGFloat = 20
        let swatches = VStack(spacing: 0) {
            Color.clear.frame(height: side)
            HStack(spacing: 0) {
                ForEach(accents, id: \.self) { accent in
                    Rectangle().fill(MailColors(accent: accent).floating.action).frame(width: side, height: side)
                }
            }
        }
        .background { FloatingSurface(shape: Rectangle()) }
        let surface = OffscreenSurface(
            swatches.over(backdrop, variant), size: CGSize(width: side * CGFloat(accents.count), height: side * 2),
            dark: variant.scheme == .dark)
        defer { surface.close() }
        let image = try surface.compositedImage()
        for (index, accent) in accents.enumerated() {
            let middle = (CGFloat(index) + 0.5) * side
            let background = image.color(at: CGPoint(x: middle, y: side / 2))
            let action = image.color(at: CGPoint(x: middle, y: side * 1.5))
            #expect(action.contrast(with: background) >= 4.5, "\(accent) over \(backdrop), \(variant)")
        }
    }

    @Test(arguments: MailBackdrop.allCases, PaletteVariant.all)
    func hoverStaysQuieterThanAPressOrTheSelection(backdrop: MailBackdrop, variant: PaletteVariant) throws {
        func row(selected: Bool = false, pressed: Bool = false, hovering: Bool = false) -> some View {
            CommandRowSurface(
                label: Color.clear.frame(width: 200), selected: selected, pressed: pressed, hovering: hovering)
        }
        let rows = VStack(spacing: 0) {
            row()
            row(hovering: true)
            row(pressed: true)
            row(selected: true)
            row(selected: true, pressed: true)
        }
        .background { FloatingSurface(shape: Rectangle()) }
        let surface = OffscreenSurface(
            rows.over(backdrop, variant), size: CGSize(width: 224, height: 180), dark: variant.scheme == .dark)
        defer { surface.close() }
        let image = try surface.compositedImage()
        for column in [CGFloat(20), 204] {
            let fills = (0..<5).map { image.color(at: CGPoint(x: column, y: CGFloat($0) * 36 + 18)) }
            let changes = fills.map { $0.distance(from: fills[0]) }
            let context: Comment = "\(changes) over \(backdrop), \(variant)"
            #expect(changes[1] >= 3 && changes[1] <= 20, context)
            #expect(changes[2] >= changes[1] * 3 / 2 && changes[3] >= changes[1] * 3 / 2, context)
            #expect(fills[4].differs(from: fills[3]), context)
        }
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

    func distance(from other: Self) -> Int {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
    }

    func differs(from other: Self, by tolerance: Int = 8) -> Bool { distance(from: other) > tolerance }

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
    private let redOffset: Int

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
        redOffset = 0
    }

    init(compositing view: NSView) throws {
        let layer = try #require(view.layer)
        let device = try #require(MTLCreateSystemDefaultDevice())
        let scale = 2
        let size = (width: Int(view.bounds.width) * scale, height: Int(view.bounds.height) * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: size.width, height: size.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let queue = try #require(device.makeCommandQueue())
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let renderer = CARenderer(
            mtlTexture: texture, options: [kCARendererColorSpace: sRGB, kCARendererMetalCommandQueue: queue])
        CATransaction.flush()
        let transform = layer.transform
        defer { layer.transform = transform }
        layer.transform = CATransform3DMakeScale(CGFloat(scale), CGFloat(scale), 1)
        renderer.layer = layer
        renderer.bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let finished = try #require(queue.makeCommandBuffer())
        finished.commit()
        finished.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: size.width * 4, from: MTLRegionMake2D(0, 0, size.width, size.height),
            mipmapLevel: 0)
        let rowLength = size.width * 4
        bytes = (0..<size.height).reversed().flatMap { row in pixels[(row * rowLength)..<((row + 1) * rowLength)] }
        bytesPerRow = rowLength
        redOffset = 2
        width = size.width
        height = size.height
        self.scale = CGFloat(scale)
    }

    func color(at point: CGPoint) -> SampledColor { color(x: Int(point.x * scale), y: Int(point.y * scale)) }

    func strongestColor(in area: CGRect, on background: SampledColor) -> SampledColor {
        colors(in: area).max { $0.contrast(with: background) < $1.contrast(with: background) } ?? background
    }

    func textContrast(in area: CGRect) -> Double {
        let halves = area.divided(atDistance: area.width / 2, from: .minXEdge)
        return [halves.slice, halves.remainder].map { half in
            let background = color(at: CGPoint(x: half.midX, y: half.minY + 1))
            return strongestColor(in: half, on: background).contrast(with: background)
        }
        .min() ?? 1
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
        return SampledColor(
            red: Int(bytes[start + redOffset]), green: Int(bytes[start + 1]), blue: Int(bytes[start + 2 - redOffset]))
    }
}

enum MailBackdrop: String, CaseIterable, CustomTestStringConvertible {
    case white, gray, black, blue, yellow, whiteThenBlack, blackThenWhite

    var testDescription: String { rawValue }

    fileprivate var colors: [NSColor] {
        switch self {
        case .white: [.white]
        case .gray: [.gray]
        case .black: [.black]
        case .blue: [.blue]
        case .yellow: [.yellow]
        case .whiteThenBlack: [.white, .black]
        case .blackThenWhite: [.black, .white]
        }
    }
}

extension View {
    func over(_ backdrop: MailBackdrop, _ variant: PaletteVariant) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                HStack(spacing: 0) {
                    ForEach(backdrop.colors, id: \.self) { Color(nsColor: $0) }
                }
            }
            .environment(\._colorSchemeContrast, variant.contrast)
    }
}

private final class RetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

@MainActor
struct OffscreenSurface {
    private let window: NSWindow
    private let host: NSView

    init(_ content: some View, size: CGSize, dark: Bool) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        window = RetinaWindow(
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

    func compositedImage() throws -> SurfaceImage {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        return try SurfaceImage(compositing: host)
    }

    func contentArea(withScrollBars style: NSScroller.Style) throws -> CGRect {
        func find(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first
        }
        let scroll = try #require(find(in: host))
        scroll.scrollerStyle = style
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        return scroll.convert(scroll.contentView.frame, to: host)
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
