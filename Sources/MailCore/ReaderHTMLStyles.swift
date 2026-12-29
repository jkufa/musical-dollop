import Foundation

struct ReaderHTMLStyles {
    private var remainingBytes = 256_000
    private var remainingSelectors = 2048
    private var remainingRules = 512
    private var inlineStyles: [Data: String] = [:]
    private var darkOverrides: [DarkOverride] = []
    private var namesHiddenElsewhere: Set<String> = []
    private let keepsDark: Bool
    private(set) var colorRules: [ColorRule] = []
    private(set) var hasRules = false
    private(set) var hasLightColors = false
    private(set) var hasDarkBackground = false
    private(set) var dropsDarkColors = false

    private lazy var mediaPattern = /@media(?:\s+(?:only\s+)?(?:all|screen)\s+and\s+|\s*)§(?:\s*and\s+§)*/
    private lazy var featurePattern =
        /\(\s*(?:(?:min|max)-width\s*:\s*[0-9]{1,4}(?:px|em|rem)|prefers-color-scheme\s*:\s*(?:dark|light))\s*\)/
    private lazy var selectorPattern = /[a-zA-Z0-9*_.#-][a-zA-Z0-9*_.#>+~ \t\r\n-]{0,127}/
    private lazy var attributePattern =
        /\[([a-z]+)(?:[~^$*|]?=(?:"[a-zA-Z0-9_#-]+"|'[a-zA-Z0-9_#-]+'|[a-zA-Z0-9_-]+))?\]/
    private lazy var pseudoPattern = /:(?:root|link|visited|not\([.#]?[a-zA-Z0-9_-]+\))/
    private lazy var harmlessPattern = /:(?:hover|active|focus|:)|\[(?:data-og|data-outlook|x-apple|owa)/
    private lazy var documentPattern = /(^|[>+~ \t\r\n])(html|:root|body)(?=$|[.#\[:>+~ \t\r\n])/.ignoresCase()
    private lazy var combinatorPattern = /[>+~](?!=)/
    private lazy var hookPattern = /[.#]([a-zA-Z0-9_-]+)/
    private lazy var classedElementPattern = /\*?([a-zA-Z0-9]*)((?:\.[a-zA-Z0-9_-]+)+)/
    private lazy var colorDeclaration = /(?:^|[;{\s])(?:color|background(?:-color|-image)?)\s*:/.ignoresCase()
    private lazy var colorPattern = /#[a-f0-9]{3,8}/
    private lazy var numberPattern = /(-?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+))([a-z]+|%)?/
    private lazy var namePattern = /-?[a-z][a-z0-9-]*/
    private lazy var fontPattern = /(?:"[a-z0-9 ._-]+"|'[a-z0-9 ._-]+')/

    init(keepsDark: Bool = true) {
        self.keepsDark = keepsDark
    }

    mutating func filter(_ sheet: String, scoped: Bool) -> String? {
        remainingBytes -= sheet.utf8.count
        let output = remainingBytes < 0 ? nil : rules(Self.withoutComments(sheet), in: Context(scoped: scoped))
        if output == nil { dropsDarkColors = true }
        return output
    }

    mutating func inline(_ style: String?) -> String? {
        guard let style else { return "" }
        let bytes = Data(style.utf8)
        if let cached = inlineStyles[bytes] { return cached }
        remainingBytes -= bytes.count
        guard remainingBytes >= 0 else { return nil }
        let result = declarations(Self.withoutComments(style), in: Context(scoped: false))
            .map(\.css).joined(separator: ";")
        inlineStyles[bytes] = result
        return result
    }

    private static func withoutComments(_ css: String) -> String {
        guard css.contains("/*") else { return css }
        var tail = css.utf8[...]
        var output: [UInt8] = []
        var comment = false
        while let byte = tail.popFirst() {
            if !comment && byte == 47 && tail.first == 42 {
                comment = true
                tail.removeFirst()
                output.append(32)
            } else if comment && byte == 42 && tail.first == 47 {
                comment = false
                tail.removeFirst()
            } else if !comment {
                output.append(byte)
            }
        }
        return String(bytes: output, encoding: .utf8) ?? ""
    }

    private typealias Block = (header: String, content: String)
    private typealias Selector = (source: Substring, css: String)

    private struct Declaration {
        let key: String
        let value: String
        let isImportant: Bool

        var css: String { "\(key):\(value)" + (isImportant ? " !important" : "") }
        var paintsBackground: Bool {
            key.hasPrefix("background") && !ReaderHTMLStyles.valuesWithoutPaint.contains(value.lowercased())
        }
    }

    private struct DarkOverride {
        let tag: String
        let classes: Set<String>
        let declarations: [Declaration]
    }

    private struct Context {
        let scoped: Bool
        var nested = false
        var dark = false
        var light = false
        var anyWidth = true
    }

    private static func split(_ css: String) -> (loose: String, blocks: [Block]) {
        var loose = ""
        var blocks: [Block] = []
        var header = ""
        var start = css.startIndex
        var depth = 0
        for index in css.indices {
            switch css[index] {
            case "{":
                if depth == 0 {
                    header = css[start..<index].trimmingCharacters(in: .whitespacesAndNewlines)
                    start = css.index(after: index)
                }
                depth += 1
            case "}" where depth > 0:
                depth -= 1
                if depth == 0 {
                    blocks.append((header, String(css[start..<index])))
                    start = css.index(after: index)
                }
            case ";" where depth == 0:
                loose += css[start...index]
                start = css.index(after: index)
            default: break
            }
        }
        return (depth == 0 ? loose + css[start...] : loose, blocks)
    }

    private mutating func rules(_ sheet: String, in context: Context) -> String? {
        var output = ""
        for block in Self.split(sheet).blocks {
            guard let rule = rule(block, in: context) else { return nil }
            output += rule
        }
        if !output.isEmpty { hasRules = true }
        return output
    }

    private mutating func rule(_ block: Block, in context: Context) -> String? {
        if block.header.hasPrefix("@") { return mediaRule(block, in: context) }
        remainingRules -= 1
        guard remainingRules >= 0 else { return nil }
        guard block.header.utf8.count <= 512 else { return drop(block, in: context) }
        let group = block.header.split(separator: ",")
        remainingSelectors -= group.count
        guard remainingSelectors >= 0 else { return nil }
        let selectors = group.compactMap { source -> Selector? in
            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
            if let css = selector(trimmed, scoped: context.scoped) { return (trimmed[...], css) }
            if !isHarmlessToDrop(source) { drop(block, in: context) }
            return nil
        }
        guard !selectors.isEmpty else { return "" }
        guard block.content.contains("{") else {
            return styled(selectors, with: block.content, in: context)
        }
        let content = Self.split(block.content)
        guard let hoisted = mediaRules(hoisting: content.blocks, outOf: block.header, in: context) else { return nil }
        return styled(selectors, with: content.loose, in: context) + hoisted
    }

    private mutating func mediaRules(
        hoisting blocks: [Block], outOf selectors: String, in context: Context
    ) -> String? {
        var output = ""
        for block in blocks {
            guard block.header.hasPrefix("@") else {
                if !isHarmlessToDrop(block.header[...]) { drop(block, in: context) }
                continue
            }
            let hoisted = (block.header, "\(selectors){\(block.content)}")
            guard let rule = mediaRule(hoisted, in: context) else { return nil }
            output += rule
        }
        return output
    }

    private mutating func mediaRule(_ block: Block, in context: Context) -> String? {
        let query = block.header.lowercased()
        let dark = query.filter { !$0.isWhitespace }.contains("prefers-color-scheme:dark")
        guard !context.nested, query.utf8.count <= 128, query.utf8.allSatisfy({ $0 < 128 }),
            query.replacing(featurePattern, with: "§").wholeMatch(of: mediaPattern) != nil, keepsDark || !dark
        else { return drop(block, in: context) }
        let light = !dark && query.contains("prefers-color-scheme")
        let inner = Context(
            scoped: context.scoped, nested: true, dark: dark, light: light, anyWidth: !query.contains("width"))
        guard let nested = rules(block.content, in: inner) else { return nil }
        return nested.isEmpty ? "" : "\(block.header){\(nested)}"
    }

    private mutating func styled(_ selectors: [Selector], with content: String, in context: Context) -> String {
        let styles = declarations(content, in: context)
        guard !styles.isEmpty else { return "" }
        if !context.light { recordVisibility(styles, for: selectors.map(\.source), in: context) }
        recordColors(styles, for: selectors, in: context)
        return selectors.map(\.css).joined(separator: ",") + "{\(styles.map(\.css).joined(separator: ";"))}"
    }

    @discardableResult
    private mutating func drop(_ block: Block, in context: Context) -> String {
        let dark = context.dark || (block.header + block.content).lowercased().contains("prefers-color-scheme")
        if dark, block.content.contains(colorDeclaration) { dropsDarkColors = true }
        return ""
    }

    private mutating func selector(_ selector: String, scoped: Bool) -> String? {
        let simple = simplified(selector)
        guard simple.wholeMatch(of: selectorPattern) != nil,
            selector.split(whereSeparator: \.isWhitespace).count <= 8
        else { return nil }
        guard scoped else { return selector }
        let inner = selector.replacing(documentPattern) { match in
            switch match.2.lowercased() {
            case "body": match.1 + ReaderHTML.bodyElement
            case "html": match.1 + ReaderHTML.rootElement
            default: match.1 + ":is(\(ReaderHTML.rootElement),[data-root])"
            }
        }
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let throughTableWrapper = inner.matches(of: combinatorPattern).prefix(8).map { match in
            "\(inner[..<match.range.upperBound]) delight-table >\(inner[match.range.upperBound...])"
        }
        return ([inner] + throughTableWrapper).map { "[data-reader-body] \($0)" }.joined(separator: ",")
    }

    private mutating func simplified(_ selector: String) -> String {
        guard selector.contains(where: { "[:".contains($0) }) else { return selector }
        return selector.replacing(attributePattern) { match in
            Self.attributesKeptVerbatim.contains(match.1) ? ".class" : String(match.0)
        }
        .replacing(pseudoPattern, with: ".class")
    }

    private mutating func isHarmlessToDrop(_ selector: Substring) -> Bool {
        selector.lowercased().contains(harmlessPattern)
    }

    func showsInDarkMode(_ tag: String, id: String?, classes: String?, style: String) -> Bool {
        let names = Set((classes ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        guard namesHiddenElsewhere.isDisjoint(with: names.union([id ?? ""])) else { return false }
        let overrides = darkOverrides.filter { override in
            override.classes.isSubset(of: names) && (override.tag.isEmpty || override.tag == tag)
        }
        .flatMap(\.declarations)
        let overridden = Set(overrides.map(\.key))
        let kept = style.split(separator: ";").filter { declaration in
            declaration.hasSuffix("!important") || !overridden.contains(String(declaration.prefix { $0 != ":" }))
        }
        return !overrides.isEmpty && !Self.hidden((kept.map(String.init) + overrides.map(\.css)).joined(separator: ";"))
    }

    private mutating func recordVisibility(
        _ declarations: [Declaration], for selectors: [Substring], in context: Context
    ) {
        let forced = declarations.filter { $0.isImportant && Self.hidingProperties.contains($0.key) }
        guard !forced.isEmpty else { return }
        let hides = Self.hidden(forced.map(\.css).joined(separator: ";"))
        for selector in selectors {
            if context.dark, context.anyWidth, let match = selector.wholeMatch(of: classedElementPattern) {
                guard darkOverrides.count < 64 else { continue }
                let classes = Set(match.2.split(separator: ".").map(String.init))
                darkOverrides.append(DarkOverride(tag: match.1.lowercased(), classes: classes, declarations: forced))
            } else if hides {
                let subject = selector.split { $0.isWhitespace || ">+~".contains($0) }.last ?? ""
                let names = subject.matches(of: hookPattern).map { String($0.1) }
                namesHiddenElsewhere.formUnion(names)
            }
        }
    }

    private mutating func recordColors(
        _ declarations: [Declaration], for selectors: [Selector], in context: Context
    ) {
        let colored = declarations.filter { $0.key == "color" || $0.key.hasPrefix("background") }
        guard !colored.isEmpty else { return }
        let colors = Self.colors(in: colored.map(\.css).joined(separator: ";"))
        colorRules += selectors.map { selector in
            ColorRule(
                selector: String(selector.source), css: selector.css, colors: colors,
                isImportant: colored.contains(where: \.isImportant), isDark: context.dark,
                alwaysApplies: context.anyWidth && !context.light)
        }
    }

    private mutating func declarations(_ style: String, in context: Context) -> [Declaration] {
        guard style.utf8.count <= 8192 else {
            if context.dark, style.contains(colorDeclaration) { dropsDarkColors = true }
            return []
        }
        return style.split(separator: ";").compactMap { declaration in
            guard let kept = parsed(declaration) else {
                if context.dark, declaration.contains(colorDeclaration) { dropsDarkColors = true }
                return nil
            }
            record(kept, in: context)
            return kept
        }
    }

    private mutating func record(_ declaration: Declaration, in context: Context) {
        guard declaration.key == "color" || declaration.key.hasPrefix("background") else { return }
        if !context.dark {
            hasLightColors = true
        } else if declaration.paintsBackground && context.anyWidth {
            hasDarkBackground = true
        }
    }

    private mutating func parsed(_ declaration: Substring) -> Declaration? {
        guard declaration.utf8.count <= 1024, let colon = declaration.firstIndex(of: ":") else { return nil }
        let key = declaration[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.properties.contains(key) else { return nil }
        let raw = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.split(separator: "!", omittingEmptySubsequences: false)
        guard let first = parts.first,
            parts.count == 1
                || (parts.count == 2
                    && parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "important")
        else { return nil }
        let value = first.trimmingCharacters(in: .whitespacesAndNewlines)
        guard valid(value, property: key) else { return nil }
        return Declaration(key: key, value: value, isImportant: parts.count == 2)
    }

    static func hidden(_ style: String) -> Bool {
        let normalized = style.lowercased().split(separator: ";")
        let hidesOverflow = normalized.contains { $0.starts(with: "overflow:hidden") }
        return normalized.contains { declaration in
            if declaration.hasPrefix("display:none") || declaration.hasPrefix("visibility:hidden") { return true }
            let value = declaration.prefix { $0 != " " }
            return value == "opacity:0" || (hidesOverflow && ["max-height:0", "max-height:0px"].contains(value))
        }
    }

    private mutating func valid(_ value: String, property: String) -> Bool {
        guard !value.isEmpty, value.utf8.allSatisfy({ $0 < 128 }), !value.contains("/*") else { return false }
        var tail = value.lowercased()[...]
        var depth = 0
        while depth >= 0, let first = tail.first {
            if first.isWhitespace || ",/".contains(first) {
                tail.removeFirst()
            } else if first == ")" {
                depth -= 1
                tail.removeFirst()
            } else if let color = tail.prefixMatch(of: colorPattern) {
                tail = tail[color.range.upperBound...]
            } else if let numeric = tail.prefixMatch(of: numberPattern) {
                guard let number = Double(numeric.1), Self.valid(number, unit: numeric.2 ?? "", property: property)
                else { return false }
                tail = tail[numeric.range.upperBound...]
            } else if let name = tail.prefixMatch(of: namePattern) {
                tail = tail[name.range.upperBound...]
                guard Self.function(name.0, tail: &tail, depth: &depth) else { return false }
            } else if ["font", "font-family"].contains(property),
                let font = tail.prefixMatch(of: fontPattern)
            {
                tail = tail[font.range.upperBound...]
            } else {
                return false
            }
        }
        return depth == 0
    }

    private static func function(_ name: Substring, tail: inout Substring, depth: inout Int) -> Bool {
        guard tail.first == "(" else { return true }
        guard functions.contains(String(name)), depth < 3 else { return false }
        depth += 1
        tail.removeFirst()
        return true
    }

    private static func valid(_ number: Double, unit: Substring, property: String) -> Bool {
        if number < 0 && property != "letter-spacing" { return false }
        let amount = abs(number)
        switch unit {
        case "deg": return amount <= 360
        case "%": return amount <= (["font", "font-size", "line-height"].contains(property) ? 400 : 100)
        case "em", "rem": return amount <= (["font", "font-size", "line-height"].contains(property) ? 5 : 128)
        case "pt", "px", "":
            if property == "font-size" { return amount <= 128 }
            if property == "line-height" { return amount <= (unit.isEmpty ? 5 : 160) }
            return amount <= 4096
        default: return false
        }
    }

    static let valuesWithoutPaint: Set<String> = ["none", "transparent", "inherit", "initial", "unset"]

    private static let attributesKeptVerbatim: Set<Substring> = [
        "class", "id", "bgcolor", "color", "width", "height", "align", "valign", "role", "dir", "lang", "href",
    ]

    private static let hidingProperties: Set<String> = [
        "display", "visibility", "opacity", "overflow", "max-height",
    ]

    private static let functions: Set<String> = ["rgb", "rgba", "hsl", "hsla", "linear-gradient", "radial-gradient"]

    private static let properties: Set<String> = [
        "background", "background-color", "background-image", "color", "display", "visibility", "float", "clear",
        "font", "font-family", "font-weight", "font-size", "font-style", "font-variant", "line-height",
        "letter-spacing", "overflow", "opacity",
        "word-spacing", "word-break", "overflow-wrap", "word-wrap", "text-align", "text-decoration", "text-transform",
        "vertical-align", "white-space", "direction", "list-style-type", "list-style-position",
        "width", "max-width", "min-width", "height", "min-height", "max-height", "box-sizing", "table-layout",
        "margin", "margin-left", "margin-right", "margin-top", "margin-bottom", "margin-inline", "margin-block",
        "padding", "padding-left", "padding-right", "padding-top", "padding-bottom", "padding-inline", "padding-block",
        "border", "border-left", "border-right", "border-top", "border-bottom", "border-block", "border-inline",
        "border-width", "border-style", "border-color", "border-radius", "border-collapse", "border-spacing",
    ]
}
