import Foundation

struct ReaderHTMLStyles {
    private var remainingBytes = 256_000
    private var remainingSelectors = 2048
    private var remainingRules = 512
    private var inlineStyles: [Data: String] = [:]
    private(set) var hasRules = false
    private(set) var hasColors = false

    private lazy var mediaPattern = /@media(?:(?:only)?(?:all|screen)and)?\((?:min|max)-width:[0-9]{1,4}(?:px|em|rem)\)/
    private lazy var selectorPattern = /[a-zA-Z0-9*_.#-][a-zA-Z0-9*_.#>+~ \t\r\n-]{0,127}/
    private lazy var classPattern = /\[class~?=(?:"[a-zA-Z0-9_-]+"|'[a-zA-Z0-9_-]+'|[a-zA-Z0-9_-]+)\]/
    private lazy var colorPattern = /#[a-f0-9]{3,8}/
    private lazy var numberPattern = /(-?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+))([a-z]+|%)?/
    private lazy var namePattern = /-?[a-z][a-z0-9-]*/
    private lazy var fontPattern = /(?:"[a-z0-9 ._-]+"|'[a-z0-9 ._-]+')/

    mutating func filter(_ sheet: String, scoped: Bool) -> String? {
        remainingBytes -= sheet.utf8.count
        guard remainingBytes >= 0 else { return nil }
        return rules(Self.withoutComments(sheet), scoped: scoped, media: true)
    }

    mutating func inline(_ style: String?) -> String? {
        guard let style else { return "" }
        let bytes = Data(style.utf8)
        if let cached = inlineStyles[bytes] { return cached }
        remainingBytes -= bytes.count
        guard remainingBytes >= 0 else { return nil }
        let result = declarations(Self.withoutComments(style))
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

    private mutating func rules(_ sheet: String, scoped: Bool, media: Bool) -> String? {
        var output = ""
        var header = ""
        var start = sheet.startIndex
        var depth = 0
        for index in sheet.indices {
            switch sheet[index] {
            case "{":
                if depth == 0 {
                    header = sheet[start..<index].trimmingCharacters(in: .whitespacesAndNewlines)
                    start = sheet.index(after: index)
                }
                depth += 1
            case "}" where depth > 0:
                depth -= 1
                if depth == 0 {
                    let content = String(sheet[start..<index])
                    guard let rule = rule(header, content: content, scoped: scoped, media: media) else { return nil }
                    output += rule
                    start = sheet.index(after: index)
                }
            case ";" where depth == 0: start = sheet.index(after: index)
            default: break
            }
        }
        if !output.isEmpty { hasRules = true }
        return output
    }

    private mutating func mediaQuery(_ header: String) -> Bool {
        guard header.utf8.count <= 128, header.utf8.allSatisfy({ $0 < 128 }) else { return false }
        let query = header.lowercased().filter { !$0.isWhitespace }
        return query.wholeMatch(of: mediaPattern) != nil
    }

    private mutating func rule(_ header: String, content: String, scoped: Bool, media: Bool) -> String? {
        if header.hasPrefix("@") {
            guard media && header.lowercased().hasPrefix("@media") && mediaQuery(header) else { return "" }
            guard let nested = rules(content, scoped: scoped, media: false) else { return nil }
            return nested.isEmpty ? "" : "\(header){\(nested)}"
        }
        remainingRules -= 1
        guard remainingRules >= 0 else { return nil }
        guard header.utf8.count <= 512 else { return "" }
        let group = header.split(separator: ",")
        remainingSelectors -= group.count
        guard remainingSelectors >= 0 else { return nil }
        let selectors = group.compactMap { raw -> String? in
            let selector = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let simple = selector.contains("[") ? selector.replacing(classPattern, with: ".class") : selector
            guard simple.wholeMatch(of: selectorPattern) != nil,
                selector.split(whereSeparator: \.isWhitespace).count <= 8
            else { return nil }
            guard scoped else { return selector }
            var parts = selector.split(whereSeparator: \.isWhitespace)
            while let first = parts.first, ["body", "html"].contains(first.lowercased()) { parts.removeFirst() }
            return (["[data-reader-body]"] + parts.map(String.init)).joined(separator: " ")
        }
        guard !selectors.isEmpty else { return "" }
        let styles = declarations(content)
        return styles.isEmpty ? "" : selectors.joined(separator: ",") + "{\(styles)}"
    }

    private mutating func declarations(_ style: String) -> String {
        guard style.utf8.count <= 8192 else { return "" }
        return style.split(separator: ";").compactMap { declaration -> String? in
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
            if key == "color" || key.hasPrefix("background") { hasColors = true }
            return "\(key):\(value)" + (parts.count == 2 ? " !important" : "")
        }.joined(separator: ";")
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
