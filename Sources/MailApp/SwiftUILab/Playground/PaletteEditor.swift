import MailApp
import SwiftUI

struct SystemColors: Equatable {
    let table: PaletteTable
    let report: ContrastReport

    private(set) static var current = SystemColors(.system())

    static func refresh() {
        let table = PaletteTable.system()
        if table != current.table { current = SystemColors(table) }
    }

    init(_ table: PaletteTable) {
        self.table = table
        report = ContrastReport(system: table)
    }
}

struct PaletteEditor: Equatable {
    private(set) var draft = ""
    private(set) var problem: SeedError?
    private(set) var seed: SRGB?
    private(set) var neutrals = NeutralStyle.native
    private(set) var palette: SeedPalette?
    private(set) var report: ContrastReport
    private var system: SystemColors

    init(system: SystemColors = .current) {
        self.system = system
        report = system.report
    }

    var shownColor: SRGB { seed ?? system.table[.action, PaletteVariant(.light, .standard)].base }

    mutating func edit(_ text: String) {
        guard text != draft else { return }
        draft = text
        problem = nil
        if Self.isComplete(text), let color = try? SRGB(hex: text) { apply(color) }
    }

    mutating func commit() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            draft = seed?.hex ?? ""
            problem = nil
            return
        }
        do throws(SeedError) {
            choose(try SRGB(hex: draft))
        } catch {
            problem = error
        }
    }

    mutating func choose(_ color: SRGB) {
        draft = color.hex
        problem = nil
        apply(color)
    }

    mutating func pick(_ color: SRGB) {
        if color != shownColor { choose(color) }
    }

    mutating func setNeutrals(_ style: NeutralStyle) {
        guard style != neutrals else { return }
        neutrals = style
        derive()
    }

    mutating func useSystemColors() {
        draft = ""
        problem = nil
        guard seed != nil else { return }
        seed = nil
        derive()
    }

    mutating func follow(_ system: SystemColors) {
        guard system != self.system else { return }
        self.system = system
        derive()
    }

    private mutating func apply(_ color: SRGB) {
        guard color != seed else { return }
        seed = color
        derive()
    }

    private mutating func derive() {
        palette = seed.map { SeedPalette(seed: $0, neutrals: neutrals, system: system.table) }
        report = palette.map(ContrastReport.init(palette:)) ?? system.report
    }

    private static func isComplete(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.hasPrefix("#") ? trimmed.dropFirst() : trimmed[...]).count == 6
    }
}

extension SeedError {
    var message: String {
        switch self {
        case .format: "Use 3 or 6 hex digits, like #808D76."
        case .transparent: "Use an opaque color, like #808D76."
        }
    }
}

struct SeedPreset: Identifiable {
    let name: String
    let color: SRGB

    var id: String { name }

    init(_ name: String, _ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.name = name
        color = SRGB(red: red, green: green, blue: blue)
    }

    static let favorites = [
        Self("Sage", 0x80, 0x8D, 0x76),
        Self("Lagoon", 0x1F, 0x7A, 0x8C),
        Self("Iris", 0x6C, 0x63, 0xC7),
        Self("Terracotta", 0xC0, 0x5F, 0x3C),
        Self("Raspberry", 0xB8, 0x32, 0x5E),
    ]

    static let extremes = [
        Self("Yellow", 0xFF, 0xE6, 0x00),
        Self("Neon", 0x39, 0xFF, 0x14),
        Self("White", 0xFF, 0xFF, 0xFF),
        Self("Black", 0x00, 0x00, 0x00),
        Self("Gray", 0x80, 0x80, 0x80),
    ]
}

extension SRGB {
    var swatch: Color {
        Color(Color.Resolved(red: Float(red), green: Float(green), blue: Float(blue)))
    }
}
