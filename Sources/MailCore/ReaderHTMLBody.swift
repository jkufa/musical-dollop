import Foundation

struct ReaderHTMLBody {
    enum Surface: Hashable {
        case body
        case nested(String)
    }

    private let background: ReaderHTMLColor?
    private let text: ReaderHTMLColor?
    private let inline: ReaderHTMLStyles.Colors
    private let names: Set<String>

    init(_ attributes: [String: String], style: String) {
        background = attributes["bgcolor"].flatMap(ReaderHTMLColor.init)
        text = attributes["text"].flatMap(ReaderHTMLColor.init)
        inline = ReaderHTMLStyles.colors(in: style)
        let classes = attributes["class", default: ""].split(whereSeparator: \.isWhitespace).map { ".\($0)" }
        names = Set(classes + [attributes["id"].map { "#\($0)" }].compactMap(\.self))
    }

    var hasAttributeColors: Bool { background != nil || text != nil }

    func rulesBelowSenderCSS(
        in sheets: ReaderHTMLStyles, showingDefaultTextOn surfaces: Set<Surface>
    ) -> String {
        guard hasAttributeColors else { return "" }
        let light = sheets.colorRules.filter { !$0.isDark && !$0.matchesRoot }
        let own = light.filter { $0.canMatchBody(named: names) }
        let steady = own.filter { $0.alwaysApplies && $0.matchesOnlyByBody }
        let ownFills = own.filter { inline.background == nil || $0.isImportant }.compactMap(\.colors.background)
        let isFilledByCSS = inline.background != nil || steady.contains { $0.colors.background != nil }
        let backdrops =
            (ownFills + [inline.background].compactMap(\.self)).map(ReaderHTMLColor.init)
            + (isFilledByCSS ? [] : [background ?? .white])
        let known = backdrops.compactMap(\.self)
        let nested =
            surfaces.compactMap(\.nestedFill).map(ReaderHTMLColor.init)
            + light.filter { !$0.canMatchBody(named: names) }.compactMap(\.colors.background).map(ReaderHTMLColor.init)

        let isExposed = surfaces.contains(.body)
        let hasOwnBackdrop = background != nil || isFilledByCSS
        let behindText = hasOwnBackdrop ? known : (isExposed ? known : []) + nested.map { $0 ?? .white }
        let legibleText = text.flatMap { behindText.allSatisfy($0.isLegible) ? $0 : nil }
        let lacksText = legibleText == nil && inline.text == nil && !steady.contains { $0.colors.text != nil }
        let takesWhiteText = lacksText && (backdrops + nested).allSatisfy { $0?.suitsWhiteText == true }
        let color = takesWhiteText ? .white : legibleText
        let hidesDefaultText = lacksText && !takesWhiteText && isExposed
        let fill = hidesDefaultText && background?.suitsWhiteText == true ? nil : background

        let keepsPageInDarkMode =
            sheets.hasDarkBackground && (fill != nil || isFilledByCSS) && !replacesPageInDarkMode(sheets)
        guard keepsPageInDarkMode else {
            let rule = rule(fill: fill, color: color)
            return rule.isEmpty ? "" : "@media (prefers-color-scheme:light){\(rule)}"
        }
        let suitsBlackText = known.count == backdrops.count && !known.contains(where: \.suitsWhiteText)
        let defaultColor = suitsBlackText || !isExposed ? ReaderHTMLColor.black : nil
        return rule(fill: fill, color: color ?? defaultColor) + darkSectionsKeepingSystemText(sheets)
    }

    private func rule(fill: ReaderHTMLColor?, color: ReaderHTMLColor?) -> String {
        let declarations = [fill.map { "background-color:\($0.css)" }, color.map { "color:\($0.css)" }]
            .compactMap(\.self)
        guard !declarations.isEmpty else { return "" }
        let attributes = [background.map { "[bgcolor=\"\($0.css)\"]" }, text.map { "[text=\"\($0.css)\"]" }]
            .compactMap(\.self).joined()
        return ":where(\(ReaderHTML.bodyElement)\(attributes)){\(declarations.joined(separator: ";"))}"
    }

    private func replacesPageInDarkMode(_ sheets: ReaderHTMLStyles) -> Bool {
        let dark = sheets.colorRules.filter(\.isDark)
        let sections = Set(dark.filter { $0.colors.background != nil }.compactMap(\.compounds.last))
        return dark.contains { rule in
            let needsDarkPage = rule.colors.background == nil && sections.isDisjoint(with: rule.compounds)
            let leavesTextToPage = rule.colors.text == nil && !rule.alwaysApplies
            return rule.matchesRoot || rule.canMatchBody(named: names) || needsDarkPage || leavesTextToPage
        }
    }

    private func darkSectionsKeepingSystemText(_ sheets: ReaderHTMLStyles) -> String {
        let sections = sheets.colorRules.filter { rule in
            guard rule.isDark, rule.colors.text == nil, let fill = rule.colors.background else { return false }
            return ReaderHTMLColor(fill)?.suitsWhiteText != false
        }
        guard !sections.isEmpty else { return "" }
        let selectors = sections.map(\.css).joined(separator: ",")
        return "@media (prefers-color-scheme:dark){:where(\(selectors)){color:CanvasText}}"
    }
}

extension ReaderHTMLBody.Surface {
    fileprivate var nestedFill: String? {
        if case .nested(let fill) = self { fill } else { nil }
    }
}

extension ReaderHTMLStyles {
    struct Colors {
        var background: String?
        var text: String?
    }

    struct ColorRule {
        let selector: String
        let css: String
        let colors: Colors
        let isImportant: Bool
        let isDark: Bool
        let alwaysApplies: Bool

        var compounds: [String] {
            selector.split { $0.isWhitespace || ">+~".contains($0) }.map { $0.lowercased() }
        }

        var matchesRoot: Bool {
            compounds.last.map { $0 == ":root" || $0.prefix(while: \.isLetter) == "html" } ?? false
        }

        var matchesOnlyByBody: Bool { compounds.dropLast().allSatisfy { ["html", ":root"].contains($0) } }

        func canMatchBody(named names: Set<String>) -> Bool {
            guard !matchesRoot, let subject = compounds.last else { return false }
            let tag = subject.prefix { $0.isLetter || $0.isNumber || $0 == "*" }
            guard ["", "*", "body"].contains(tag) else { return false }
            let hooks = subject.dropFirst(tag.count)
            guard !hooks.contains(where: { "[]:=".contains($0) }) else { return true }
            let required = hooks.replacing(".", with: " .").replacing("#", with: " #").split(separator: " ")
            return Set(required.map(String.init)).isSubset(of: names.map { $0.lowercased() })
        }
    }

    static func colors(in css: String) -> Colors {
        css.split(separator: ";").reduce(into: Colors()) { colors, declaration in
            let key = declaration.prefix { $0 != ":" }
            let raw = declaration.dropFirst(key.count + 1).prefix { $0 != "!" }
            let value = raw.trimmingCharacters(in: .whitespaces)
            let visible = valuesWithoutPaint.contains(value.lowercased()) ? nil : value
            switch key {
            case "color": colors.text = visible
            case "background", "background-color": colors.background = visible
            case "background-image": colors.background = visible ?? colors.background
            default: break
            }
        }
    }
}
