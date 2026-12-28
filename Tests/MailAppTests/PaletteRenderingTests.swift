import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct PaletteRenderingTests {
    @Test(arguments: PaletteScene.all, [false, true])
    fileprivate func rowsStayReadableInEverySelection(_ scene: PaletteScene, withoutColor: Bool) throws {
        let outlined = withoutColor || scene.variant.contrast == .increased
        let palette = try scene.palette()
        let colors = MailColors(palette: palette)
        let height: CGFloat = 90
        let content = VStack(spacing: 0) {
            ForEach(RowSelection.allCases, id: \.self) { selection in
                DesignInboxRow(.conversation, density: .comfortable, selection: selection, unread: true)
                    .frame(height: height)
                    .environment(\._accessibilityDifferentiateWithoutColor, withoutColor)
                    .overlay(alignment: .top) {
                        let row = colors.inboxRow(selection)
                        Swatches([row.detail, row.text])
                    }
            }
        }
        let size = CGSize(width: 360, height: height * CGFloat(RowSelection.allCases.count))
        let image = try scene.image(of: content, palette: palette, size: size)
        for (index, selection) in RowSelection.allCases.enumerated() {
            let context: Comment = "\(scene), \(selection)"
            let top = CGFloat(index) * height
            let middle = top + height / 2
            let outside = image.color(at: CGPoint(x: 2, y: middle))
            let fill = image.color(at: CGPoint(x: 10, y: middle))
            let edge = image.color(at: CGPoint(x: 6.5, y: middle))
            let dot = image.strongestColor(in: CGRect(x: 15, y: top + 8, width: 8, height: 26), on: fill)
            let text = try Swatches.colors(in: image, y: top + Swatches.side / 2, width: size.width, count: 2)
            #expect(dot.contrast(with: fill) >= 3, context)
            #expect(text.allSatisfy { $0.contrast(with: fill) >= 4.5 }, context)
            #expect((fill == outside) == (selection == .ordinary), context)
            if selection == .ordinary || !outlined { #expect(edge == fill, context) }
            if selection == .emphasized { #expect(edge.contrast(with: outside) >= 3, context) }
            if selection == .unemphasized && outlined {
                #expect(min(edge.contrast(with: fill), edge.contrast(with: outside)) >= 3, context)
            }
        }
    }

    @Test(arguments: PaletteScene.overMaterial)
    fileprivate func commandsStayReadableOverTheMaterial(_ scene: PaletteScene) throws {
        let palette = try scene.palette()
        let colors = MailColors(palette: palette)
        let content = VStack(spacing: 4) {
            ForEach([true, false], id: \.self) { selected in
                DesignCommandRow(
                    .settle, selected: selected, appearance: .suggested(for: "Travel"), action: { () }
                )
                .overlay {
                    Swatches([selected ? colors.commandSelection.detail : colors.secondaryText, colors.text])
                }
            }
        }
        .padding(10)
        .background(.regularMaterial)
        let size = CGSize(width: 320, height: 96)
        let image = try scene.image(of: content, palette: palette, size: size)
        let material = image.color(at: CGPoint(x: 4, y: 28))
        let fill = image.color(at: CGPoint(x: 18, y: 28))
        let outline = image.color(at: CGPoint(x: 10.5, y: 28))
        let selected = try Swatches.colors(in: image, y: 28, width: size.width, count: 2)
        let ordinary = try Swatches.colors(in: image, y: 68, width: size.width, count: 2)
        let context: Comment = "\(scene), material \(material), fill \(fill)"
        #expect(fill != material, context)
        #expect(outline.contrast(with: fill) >= 3, context)
        #expect(outline.contrast(with: material) >= 3, context)
        #expect(selected.allSatisfy { $0.contrast(with: fill) >= 4.5 }, context)
        #expect(scene.usesSystemSecondaryInLight || ordinary[0].contrast(with: material) >= 4.5, context)
        #expect(ordinary[1].contrast(with: material) >= 4.5, context)
    }

    @Test(arguments: PaletteScene.all)
    fileprivate func sidebarStaysReadable(_ scene: PaletteScene) throws {
        let palette = try scene.palette()
        let colors = MailColors(palette: palette)
        let content = VStack(spacing: 0) {
            ForEach([DesignSection.focus, .allMail]) { section in
                DesignSidebarRow(
                    section, selected: section == .focus, appearance: .suggested(for: "Travel"), action: { () }
                )
                .overlay(alignment: .trailing) {
                    Swatches([colors.text, colors.secondaryText]).padding(.trailing, 20)
                }
            }
        }
        .padding(8)
        let size = CGSize(width: 220, height: 78)
        let image = try scene.image(of: content, palette: palette, size: size)
        let context: Comment = "\(scene)"
        let outside = image.color(at: CGPoint(x: 3, y: 23.5))
        let fill = image.color(at: CGPoint(x: 13, y: 23.5))
        let outline = image.color(at: CGPoint(x: 8.5, y: 23.5))
        let selected = try Swatches.colors(in: image, y: 23.5, width: size.width, count: 1)
        let ordinary = try Swatches.colors(in: image, y: 54.5, width: size.width, count: 2)
        #expect(fill != outside, context)
        #expect(selected[0].contrast(with: fill) >= 4.5, context)
        #expect(ordinary[0].contrast(with: outside) >= 4.5, context)
        #expect(scene.usesSystemSecondaryInLight || ordinary[1].contrast(with: outside) >= 4.5, context)
        if scene.variant.contrast == .increased {
            #expect(outline.contrast(with: fill) >= 3, context)
            #expect(outline.contrast(with: outside) >= 3, context)
        } else {
            #expect(outline == fill, context)
        }
    }

    @Test(arguments: PaletteScene.overMaterial)
    fileprivate func toastsStayReadableOverTheirMaterial(_ scene: PaletteScene) throws {
        let palette = try scene.palette()
        let colors = MailColors(palette: palette)
        let content = NoticeToast(
            notice: MailNotice("Settled"), dismiss: { () },
            actions: {
                Swatches([.tint, colors.text, colors.problemSymbol, colors.secondaryText])
            })
        let size = CGSize(width: 320, height: 70)
        let image = try scene.image(of: content, palette: palette, size: size)
        let sampled = try Swatches.colors(in: image, y: 35, width: size.width, count: 4, includingBackdrop: true)
        let material = sampled[4]
        let context: Comment = "\(scene), material \(material)"
        #expect(sampled[0].contrast(with: material) >= 4.5, context)
        #expect(sampled[1].contrast(with: material) >= 4.5, context)
        #expect(sampled[2].contrast(with: material) >= 3, context)
        #expect(scene.usesSystemSecondaryInLight || sampled[3].contrast(with: material) >= 4.5, context)
    }

    @Test(arguments: PaletteScene.all)
    fileprivate func problemsAndLinksStayReadableOnTheList(_ scene: PaletteScene) throws {
        let palette = try scene.palette()
        let colors = MailColors(palette: palette)
        let content = VStack(alignment: .leading, spacing: 0) {
            ProblemLabel("Try again").padding(.leading, 12).frame(height: 40)
            Swatches([colors.problemSymbol, .tint, colors.action]).frame(height: 40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        let size = CGSize(width: 220, height: 80)
        let image = try scene.image(of: content, palette: palette, size: size)
        let context: Comment = "\(scene)"
        let list = image.color(at: CGPoint(x: 3, y: 20))
        let symbol = image.mostColorfulColor(in: CGRect(x: 12, y: 8, width: 16, height: 24))
        let message = image.strongestColor(in: CGRect(x: 36, y: 8, width: 60, height: 24), on: list)
        let sampled = try Swatches.colors(in: image, y: 60, width: size.width, count: 3)
        #expect(symbol.red > symbol.green + 60 && symbol.red > symbol.blue + 60, context)
        #expect(message.contrast(with: list) >= 4.5, context)
        #expect(sampled[0].contrast(with: list) >= 3, context)
        #expect(sampled[1].contrast(with: list) >= 4.5, context)
        #expect(sampled[1] == sampled[2], context)
    }

    @Test(arguments: [false, true])
    func rolesWithoutAPaletteDrawTheNativeStyles(dark: Bool) throws {
        let colors = MailColors()
        let roles = RoleSwatches(
            text: colors.text, secondary: colors.secondaryText, action: colors.action, separator: colors.separator,
            fill: colors.navigationSelection.fill)
        let native = RoleSwatches(
            text: HierarchicalShapeStyle.primary, secondary: HierarchicalShapeStyle.secondary,
            action: TintShapeStyle.tint, separator: SeparatorShapeStyle.separator,
            fill: HierarchicalShapeStyle.quaternary)
        let drawn = try specimen(roles, dark: dark)
        let expected = try specimen(native, dark: dark)
        #expect(drawn == expected)
    }

    @Test(arguments: [false, true])
    func aSurfaceWithoutAPaletteChangesNothing(dark: Bool) throws {
        let drawn = try specimen(NativeControls().paletteSurface(), dark: dark)
        let background = Color(nsColor: .controlBackgroundColor)
        let expected = try specimen(NativeControls().background(background), dark: dark)
        #expect(drawn == expected)
    }

    @Test func aTextFieldKeepsItsEditorWhileThePaletteChanges() throws {
        let model = PaletteModel()
        let window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 480), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PaletteField(model: model))
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        let field = try #require(textFields(in: host).first)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor())
        let system = PaletteTable.system()
        let yellow = SRGB(red: 1.0, green: 0.9, blue: 0)
        let palettes: [SeedPalette?] = [
            SeedPalette(seed: yellow, neutrals: .native, system: system),
            SeedPalette(seed: yellow, neutrals: .tinted, system: system), nil,
        ]
        for palette in palettes {
            model.palette = palette
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            #expect(textFields(in: host).first === field)
            #expect(field.currentEditor() === editor)
        }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { subview in
            (subview as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? textFields(in: subview)
        }
    }

    private func specimen(_ content: some View, dark: Bool) throws -> Data {
        let host = NSHostingView(rootView: content.frame(width: 320, height: 480))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 480), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }
}

private struct PaletteScene: CustomTestStringConvertible, CustomStringConvertible {
    let seed: String
    let neutrals: NeutralStyle
    let variant: PaletteVariant
    var reducesTransparency = false

    static let all = ["#808D76", "#FFE600", "#000000", "#FFFFFF", "#39FF14"].flatMap { seed in
        NeutralStyle.allCases.flatMap { neutrals in
            PaletteVariant.all.map { Self(seed: seed, neutrals: neutrals, variant: $0) }
        }
    }

    static let overMaterial = [false, true].flatMap { reducesTransparency in
        all.map { scene in
            Self(
                seed: scene.seed, neutrals: scene.neutrals, variant: scene.variant,
                reducesTransparency: reducesTransparency)
        }
    }

    var description: String {
        "\(seed) \(neutrals) \(variant.scheme) \(variant.contrast)\(reducesTransparency ? " opaque" : "")"
    }
    var testDescription: String { description }
    var usesSystemSecondaryInLight: Bool { neutrals == .native && variant.scheme == .light }

    @MainActor func palette() throws -> SeedPalette {
        SeedPalette(
            seed: try SRGB(hex: seed), neutrals: neutrals, system: .system(reducesTransparency: reducesTransparency))
    }

    @MainActor func image(of content: some View, palette: SeedPalette, size: CGSize) throws -> SurfaceImage {
        let surface = OffscreenSurface(
            content
                .frame(width: size.width, height: size.height)
                .paletteSurface()
                .environment(\.designPalette, palette)
                .environment(\._colorSchemeContrast, variant.contrast)
                .environment(\._accessibilityReduceTransparency, reducesTransparency)
                .transaction { $0.disablesAnimations = true },
            size: size, dark: variant.scheme == .dark)
        defer { surface.close() }
        return try surface.image()
    }
}

private struct Swatches: View {
    static let side: CGFloat = 12
    private static let marker = SampledColor(red: 255, green: 0, blue: 255)

    private let styles: [AnyShapeStyle]

    init(_ styles: [any ShapeStyle]) {
        self.styles = styles.map { style in AnyShapeStyle(style) }
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Color(cgColor: CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)))
                .frame(width: Self.side, height: Self.side)
            ForEach(styles.indices, id: \.self) { index in
                Rectangle().fill(styles[index]).frame(width: Self.side, height: Self.side)
            }
            Color.clear.frame(width: Self.side, height: Self.side)
        }
    }

    @MainActor static func colors(
        in image: SurfaceImage, y middle: CGFloat, width: CGFloat, count: Int, includingBackdrop: Bool = false
    ) throws -> [SampledColor] {
        let start = try #require(
            stride(from: CGFloat(0), to: width, by: 0.5).first { offset in
                image.color(at: CGPoint(x: offset, y: middle)) == marker
            })
        return (1...(includingBackdrop ? count + 1 : count)).map { index in
            image.color(at: CGPoint(x: start + (CGFloat(index) + 0.5) * side, y: middle))
        }
    }
}

private struct RoleSwatches<
    Primary: ShapeStyle, Secondary: ShapeStyle, Action: ShapeStyle, Separator: ShapeStyle, Fill: ShapeStyle
>: View {
    let text: Primary
    let secondary: Secondary
    let action: Action
    let separator: Separator
    let fill: Fill

    var body: some View {
        VStack(spacing: 0) {
            roles
            roles.background(.regularMaterial)
            roles.foregroundStyle(.blue).tint(.green)
        }
    }

    private var roles: some View {
        VStack(spacing: 4) {
            Text("Primary").foregroundStyle(text)
            Label("Secondary", systemImage: "tray").foregroundStyle(secondary)
            Text("Action").foregroundStyle(action)
            RoundedRectangle(cornerRadius: 6).strokeBorder(separator).frame(height: 20)
            RoundedRectangle(cornerRadius: 6).fill(fill).frame(height: 20)
        }
        .padding(10)
    }
}

private struct NativeControls: View {
    @State private var text = "Subject"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Primary")
            Text("Secondary").foregroundStyle(.secondary)
            Text("Tint").foregroundStyle(.tint)
            DesignActions()
            Button("Cancel") { text = "" }
            Button("Plain") { text = "" }.buttonStyle(.plain)
            Toggle("Checkbox", isOn: .constant(true))
            TextField("Subject", text: $text)
            Label("Tray", systemImage: "tray")
            Divider()
            Text("Material").padding(8).background(.regularMaterial)
            GroupBox("Group") { Text("Inside") }
            DesignInboxRow(.replies, density: .compact, selection: .emphasized, unread: true)
        }
        .padding(12)
    }
}

@MainActor
@Observable
private final class PaletteModel {
    var palette: SeedPalette?
}

private struct PaletteField: View {
    let model: PaletteModel

    var body: some View {
        NativeControls().paletteSurface().environment(\.designPalette, model.palette)
    }
}
