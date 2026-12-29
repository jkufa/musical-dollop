import Foundation
import SwiftUI
import Testing

@testable import MailApp

@MainActor
struct DesignCatalogTests {
    private static let fonts: [String: (MailTheme) -> Font] = [
        "senderFont": \.senderFont, "listSubjectFont": \.listSubjectFont, "previewFont": \.previewFont,
        "metadataFont": \.metadataFont, "subjectFont": \.subjectFont, "messageFont": \.messageFont,
        "editorFont": { Font($0.editorFont) },
    ]
    private static let measures: [String: (MailTheme) -> CGFloat] = [
        "previewLines": { CGFloat($0.previewLines) }, "rowInset": \.rowInset,
        "rowVerticalPadding": \.rowVerticalPadding, "readerInset": \.readerInset, "pageMargin": \.pageMargin,
        "composerWidth": \.composerWidth,
        "readerWidth": \.readerWidth, "toastWidth": \.toastWidth, "toastBottomInset": \.toastBottomInset,
        "toolbarHeight": \.toolbarHeight, "messagePointSize": \.messagePointSize,
        "textColumn": \.textColumn, "iconColumn": \.iconColumn, "iconGap": \.iconGap,
        "categoryWidth": \.categoryWidth, "toolTarget": \.toolTarget,
    ]

    @Test func catalogListsEveryFontAndMeasureInTheTheme() throws {
        let tokens = try declarations(in: "MailTheme")
        let fontTypes: Set = ["Font", "NSFont"]
        let measureTypes: Set = ["CGFloat", "Int"]
        let catalog = DesignCatalog(density: .comfortable)
        #expect(catalog.fonts.map(\.name).sorted() == tokens.names(of: fontTypes))
        #expect(catalog.measures.map(\.name).sorted() == tokens.names(of: measureTypes))
        #expect(Set(tokens.map(\.type)).subtracting(fontTypes).subtracting(measureTypes) == ["MailColors"])
    }

    @Test func catalogListsEveryColorRoleInTheTheme() throws {
        let rows = RowSelection.allCases.map { "inboxRow(.\($0))" }
        let properties = try declarations(in: "MailColors").map(\.name)
        let functions = try matches(of: #/\n    func (?<name>\w+)\(/#, in: "MailColors").map { String($0.output.name) }
        #expect(functions == ["inboxRow"])
        #expect(DesignCatalog(density: .comfortable).colors.map(\.name).sorted() == (rows + properties).sorted())
    }

    @Test(arguments: Density.allCases)
    func fontsAndMeasuresMatchTheTheme(density: Density) throws {
        let theme = MailTheme(density: density)
        let catalog = DesignCatalog(density: density)
        #expect(Set(catalog.fonts.map(\.name)) == Set(Self.fonts.keys))
        #expect(Set(catalog.measures.map(\.name)) == Set(Self.measures.keys))
        for font in catalog.fonts {
            let expected = try #require(Self.fonts[font.name])
            #expect(font.font == expected(theme), "\(font.name)")
        }
        for measure in catalog.measures {
            let expected = try #require(Self.measures[measure.name])
            #expect(measure.value == expected(theme), "\(measure.name)")
        }
    }

    @Test(arguments: PaletteVariant.all, [nil, NeutralStyle.native, .tinted])
    func colorsMatchTheTheme(variant: PaletteVariant, neutrals: NeutralStyle?) throws {
        let contrast = variant.contrast
        let environment = environment(variant.scheme, contrast)
        let palette = neutrals.map { neutrals in
            SeedPalette(seed: SRGB(red: 0.5, green: 0.55, blue: 0.46), neutrals: neutrals, system: .system())
        }
        let colors = MailTheme(density: .comfortable, palette: palette).colors
        let navigation = colors.navigationSelection
        let rows: [(String, [String: ContrastStyle?])] = RowSelection.allCases.map { selection in
            ("inboxRow(.\(selection))", parts(of: colors.inboxRow(selection)))
        }
        let surfaces: [(String, [String: ContrastStyle?])] = [
            ("commandSelection", parts(of: colors.commandSelection)), ("floating", parts(of: colors.floating)),
            ("navigationSelection", ["fill": navigation.fill.replacement, "outline": navigation.outline]),
            ("problemSymbol", ["symbol": colors.problemSymbol]),
            ("listBackground", ["fill": colors.listBackground]),
        ]
        let styles: [(String, [String: ContrastStyle?])] = [
            ("text", ["text": colors.text.replacement ?? ContrastStyle(.primary)]),
            ("secondaryText", ["text": colors.secondaryText.replacement ?? ContrastStyle(.secondary)]),
            ("action", ["text": colors.action.replacement ?? ContrastStyle(.accentColor)]),
            ("separator", ["line": colors.separator.replacement ?? ContrastStyle(Color(nsColor: .separatorColor))]),
        ]
        let expected = rows + surfaces + styles
        let roles = DesignCatalog(density: .comfortable, palette: palette).colors
        #expect(Set(roles.map(\.name)) == Set(expected.map(\.0)))
        for (name, parts) in expected {
            let role = try #require(roles.first { $0.name == name })
            #expect(role.colors.map(\.name).sorted() == parts.keys.sorted(), "\(name)")
            for part in role.colors {
                let style = try #require(parts[part.name])
                #expect(
                    part.color(environment)?.resolve(in: environment)
                        == style?.color(for: contrast).resolve(in: environment),
                    "\(name).\(part.name)")
            }
        }
    }

    @Test(arguments: [ColorScheme.light, .dark], [ColorSchemeContrast.standard, .increased])
    func categoriesMatchTheirLabels(scheme: ColorScheme, contrast: ColorSchemeContrast) {
        let environment = environment(scheme, contrast)
        let categories = DesignCatalog(density: .comfortable).categories.colors
        #expect(categories.map(\.name) == CategoryColor.allCases.map(\.rawValue))
        #expect(
            categories.map { $0.color(environment)?.resolve(in: environment) }
                == CategoryColor.allCases.map { $0.label.color(for: contrast).resolve(in: environment) })
    }

    private func parts(of colors: Any) -> [String: ContrastStyle?] {
        let parts = Mirror(reflecting: colors).children.map { part in
            let text = (part.value as? SystemStyle<HierarchicalShapeStyle>).map { style in
                style.replacement ?? ContrastStyle(.primary)
            }
            return (part.label ?? "", part.value as? ContrastStyle ?? text)
        }
        return Dictionary(uniqueKeysWithValues: parts)
    }

    private func environment(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> EnvironmentValues {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        environment._colorSchemeContrast = contrast
        return environment
    }
}

private struct Declaration {
    let name: String
    let type: String
}

extension [Declaration] {
    fileprivate func names(of types: Set<String>) -> [String] {
        filter { types.contains($0.type) }.map(\.name).sorted()
    }
}

private func declarations(in type: String) throws -> [Declaration] {
    try matches(of: #/\n    var (?<name>\w+): (?<type>[^\n{=]+) \{/#, in: type).map { match in
        Declaration(name: String(match.output.name), type: String(match.output.type))
    }
}

private func matches<Output>(of pattern: Regex<Output>, in type: String) throws -> [Regex<Output>.Match] {
    let theme = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Sources/MailApp/Theme.swift").standardizedFileURL
    let source = try String(contentsOf: theme, encoding: .utf8)
    let start = try #require(source.range(of: "\nstruct \(type)"))
    let end = try #require(source.range(of: "\n}\n", range: start.upperBound..<source.endIndex))
    let found = String(source[start.upperBound..<end.lowerBound]).matches(of: pattern)
    try #require(!found.isEmpty)
    return found
}
