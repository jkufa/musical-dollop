import Foundation
import libxml2

public struct ReaderHTML: Sendable {
    public let markup: String
    public let text: String
    public let images: [String]
    public let invisibleImages: Set<Int>
    public let omittedImages: Int
    public let hasAuthorColors: Bool
    public let hasDarkDesign: Bool

    public var followsAppearance: Bool { !hasAuthorColors || hasDarkDesign }

    static let rootElement = "delight-html"
    static let bodyElement = "delight-message"

    public static func prepare(_ source: String, forDisplay: Bool = false) -> ReaderHTML? {
        let size = source.utf8.count
        guard (1...2_000_000).contains(size), withinParserLimits(source) else { return nil }
        let options =
            HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
            | HTML_PARSE_IGNORE_ENC.rawValue | HTML_PARSE_NODEFDTD.rawValue
        guard let document = htmlReadMemory(source, Int32(size), nil, "UTF-8", Int32(options)) else { return nil }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document) else { return nil }
        var writer = ReaderHTMLWriter(forDisplay: forDisplay)
        let html = writer.serialize(root)
        guard writer.dropsDarkColors else { return html }
        var light = ReaderHTMLWriter(forDisplay: forDisplay, keepsDark: false)
        return light.serialize(root)
    }

    private static func withinParserLimits(_ source: String) -> Bool {
        var tags = 0
        var spaces = 0
        var inTag = false
        var quote: UInt8?
        for byte in source.utf8 {
            switch byte {
            case 0: return false
            case 60:
                tags += 1
                inTag = true
                spaces = 0
                quote = nil
            case 34, 39:
                if quote == nil || quote == byte { quote = quote == nil ? byte : nil }
            case 62 where quote == nil: inTag = false
            case 9...13, 32: spaces += inTag ? 1 : 0
            default: break
            }
            guard tags <= 40_000, spaces <= 2048 else { return false }
        }
        return true
    }
}

private struct BodyAttributeColors {
    static let keywordsThatNameNoColor: Set<String> = [
        "transparent", "currentcolor", "inherit", "initial", "unset", "revert",
    ]

    var background: String?
    var text: String?

    var stylesheetBelowSenderCSS: String {
        let colors = [("bgcolor", "background-color", background), ("text", "color", text)]
            .compactMap { attribute, property, value in value.map { (attribute, property, $0) } }
        guard !colors.isEmpty else { return "" }
        let attributes = colors.map { "[\($0.0)=\"\($0.2)\"]" }.joined()
        let declarations = colors.map { "\($0.1):\($0.2)" }.joined(separator: ";")
        let rule = ":where(\(ReaderHTML.bodyElement)\(attributes)){\(declarations)}"
        let ruleIfBackgroundPaints = background.map { "@supports (color:\($0)){\(rule)}" } ?? rule
        return "<style>@media (prefers-color-scheme:light){\(ruleIfBackgroundPaints)}</style>"
    }
}

private struct ReaderHTMLWriter {
    private enum Visibility { case shown, shownInDarkMode, hidden }

    let forDisplay: Bool
    private var markup = ""
    private var searchable = ""
    private var hasVisibleImage = false
    private var hasColorAttribute = false
    private var images: [String] = []
    private var indices: [String: Int] = [:]
    private var visibleImages: Set<Int> = []
    private var darkModeImages: Set<Int> = []
    private var omittedImages = 0
    private var nodes = 0
    private var sheets: ReaderHTMLStyles
    private lazy var languagePattern = /[a-zA-Z0-9-]{1,63}/
    private lazy var colorPattern = /(?:#[0-9a-fA-F]{3,8}|[a-zA-Z]{1,32})/
    private lazy var opaqueColorPattern = /#(?:[0-9a-fA-F]{3}){1,2}|[a-zA-Z]{1,32}/
    private lazy var fontSizePattern = /[+-]?[1-7]/

    var dropsDarkColors: Bool { sheets.dropsDarkColors }

    init(forDisplay: Bool, keepsDark: Bool = true) {
        self.forDisplay = forDisplay
        sheets = ReaderHTMLStyles(keepsDark: keepsDark)
    }

    mutating func serialize(_ root: xmlNodePtr) -> ReaderHTML? {
        guard visit(root, depth: 0, visibility: .shown), markup.utf8.count <= 2_000_000 else { return nil }
        let text = searchable.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard
            hasVisibleImage
                || text.unicodeScalars.contains(where: { scalar in
                    !scalar.properties.isDefaultIgnorableCodePoint && !scalar.properties.isWhitespace
                })
        else { return nil }
        if forDisplay && sheets.hasRules {
            markup = "<div data-reader-body>\(markup)</div>"
        }
        let hasAuthorColors = hasColorAttribute || sheets.hasLightColors
        let shownImages =
            hasAuthorColors && !sheets.hasDarkBackground ? visibleImages : visibleImages.union(darkModeImages)
        return ReaderHTML(
            markup: markup, text: text, images: images,
            invisibleImages: Set(images.indices).subtracting(shownImages), omittedImages: omittedImages,
            hasAuthorColors: hasAuthorColors, hasDarkDesign: sheets.hasDarkBackground)
    }

    private mutating func visit(_ node: xmlNodePtr, depth: Int, visibility: Visibility) -> Bool {
        nodes += 1
        guard nodes <= 24_000, depth <= 80 else { return false }
        let item = node.pointee
        if item.type == XML_TEXT_NODE || item.type == XML_CDATA_SECTION_NODE {
            if let content = item.content {
                let value = String(cString: content)
                markup += Self.escape(value)
                if visibility == .shown { searchable += value }
            }
            return true
        }
        guard item.type == XML_ELEMENT_NODE, let name = item.name else { return true }
        let tag = String(cString: name)
        if Self.excluded.contains(tag) { return true }
        return visitElement(tag, item: item, depth: depth, visibility: visibility)
    }

    private mutating func visitElement(_ tag: String, item: xmlNode, depth: Int, visibility: Visibility) -> Bool {
        if tag == "style" { return stylesheet(item) }
        guard let attributes = Self.attributes(item.properties) else { return false }
        if attributes["hidden"] != nil { return true }
        let style = sheets.inline(attributes["style"]) ?? ""
        let rendered = Self.visibility(of: style, in: visibility) {
            sheets.showsInDarkMode(tag, id: attributes["id"], classes: attributes["class"], style: style)
        }
        let block = Self.blocks.contains(tag)
        if block { searchable += " " }
        let element = open(tag, attributes: attributes, style: style, visibility: rendered)
        guard children(item.children, head: tag == "head", depth: depth + 1, visibility: rendered) else { return false }
        if let element, !Self.void.contains(element) { markup += "</\(element)>" }
        if block { searchable += " " }
        return true
    }

    private static func visibility(
        of style: String, in parent: Visibility, revealedInDarkMode: () -> Bool
    ) -> Visibility {
        guard parent != .hidden, ReaderHTMLStyles.hidden(style) else { return parent }
        return revealedInDarkMode() ? .shownInDarkMode : .hidden
    }

    private mutating func stylesheet(_ item: xmlNode) -> Bool {
        guard let content = item.children?.pointee.content else { return true }
        guard let css = sheets.filter(String(cString: content), scoped: forDisplay) else { return true }
        if !css.isEmpty { markup += "<style>\(css)</style>" }
        return true
    }

    private mutating func children(_ first: xmlNodePtr?, head: Bool, depth: Int, visibility: Visibility) -> Bool {
        var child = first
        while let next = child {
            if !head || next.pointee.name.map({ String(cString: $0) == "style" }) == true {
                guard visit(next, depth: depth, visibility: visibility) else { return false }
            }
            child = next.pointee.next
        }
        return true
    }

    private mutating func fields(for tag: String, attributes: [String: String]) -> String {
        var fields = ""
        for key in attributes.keys.sorted() {
            guard let raw = attributes[key] else { continue }
            let value = Self.normalized(raw, for: key, in: tag)
            guard allowed(key, value: value, tag: tag) else { continue }
            if key == "bgcolor" || key == "color" { hasColorAttribute = true }
            fields += Self.field(key, value)
        }
        return fields
    }

    private mutating func open(
        _ tag: String, attributes: [String: String], style: String, visibility: Visibility
    ) -> String? {
        let container = tag == "body" || tag == "html"
        guard container || Self.allowed.contains(tag) else { return nil }
        let standIn = tag == "body" ? ReaderHTML.bodyElement : ReaderHTML.rootElement
        let element = container && forDisplay ? standIn : tag
        let bodyColors = tag == "body" ? bodyColors(attributes) : BodyAttributeColors()
        if forDisplay { markup += bodyColors.stylesheetBelowSenderCSS }
        var fields = fields(for: tag, attributes: attributes)
        if let text = bodyColors.text { fields += Self.field("text", text) }
        if !style.isEmpty { fields += Self.field("style", style) }
        if tag == "a", attributes["id"] == nil, let name = attributes["name"], Self.validID(name) {
            fields += Self.field("id", name)
        }
        if tag == "img" { fields += image(attributes, style: style, visibility: visibility) }
        if container && fields.isEmpty && !forDisplay { return nil }
        markup += "<\(element)\(fields)>"
        return element
    }

    private mutating func bodyColors(_ attributes: [String: String]) -> BodyAttributeColors {
        let background = attributes["bgcolor"].flatMap { opaqueColor($0) }
        let namesBackground = attributes["bgcolor"] != nil || !attributes["background", default: ""].isEmpty
        let losesBackgroundBehindText = namesBackground && background == nil
        guard !losesBackgroundBehindText else { return BodyAttributeColors() }
        return BodyAttributeColors(background: background, text: attributes["text"].flatMap { opaqueColor($0) })
    }

    private mutating func opaqueColor(_ value: String) -> String? {
        let isColor =
            value.wholeMatch(of: opaqueColorPattern) != nil
            && !BodyAttributeColors.keywordsThatNameNoColor.contains(value.lowercased())
        return isColor ? value : nil
    }

    private mutating func image(_ attributes: [String: String], style: String, visibility: Visibility) -> String {
        let visible = visibility == .shown
        let isPixel = Self.isPixel(attributes, style: style)
        if visible, let alt = attributes["alt"], alt.utf8.count <= 2048 { searchable += " \(alt) " }
        guard let source = attributes["src"], let index = imageIndex(source) else {
            if visible && !isPixel { omittedImages += 1 }
            return ""
        }
        hasVisibleImage = hasVisibleImage || visible
        guard !isPixel else { return imageField(index, source: source) }
        switch visibility {
        case .shown: visibleImages.insert(index)
        case .shownInDarkMode: darkModeImages.insert(index)
        case .hidden: break
        }
        return imageField(index, source: source)
    }

    private func imageField(_ index: Int, source: String) -> String {
        forDisplay ? Self.field("data-image", String(index)) : Self.field("src", source)
    }

    private static func isPixel(_ attributes: [String: String], style: String) -> Bool {
        let declared = style.lowercased().split(separator: ";").compactMap { declaration -> String? in
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, ["width", "height", "max-width", "max-height"].contains(parts[0]) else {
                return nil
            }
            return parts[1]
        }
        return (["width", "height"].compactMap { attributes[$0] } + declared).contains { value in
            length(value).map { $0.number == 0 || $0.number <= 2 && $0.isPixels } ?? false
        }
    }

    private static func length(_ value: String) -> (number: Double, isPixels: Bool)? {
        let size = value.lowercased().prefix { $0 != "!" }.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = size.prefix { "+-.0123456789".contains($0) }
        let unit = size.dropFirst(digits.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(digits).map { ($0, ["", "px"].contains(unit)) }
    }

    private static func normalized(_ value: String, for key: String, in tag: String) -> String {
        switch key {
        case "href": return value.trimmingCharacters(in: .whitespacesAndNewlines)
        case "width" where tag == "img", "height" where tag == "img":
            guard let (number, isPixels) = length(value), number == 0 || isPixels, number <= 4_096 else { return value }
            return String(Int(max(0, number).rounded(.up)))
        default: return value
        }
    }

    private mutating func imageIndex(_ source: String) -> Int? {
        if let index = indices[source] { return index }
        guard images.count < 64, Self.validImage(source) else { return nil }
        let index = images.count
        indices[source] = index
        images.append(source)
        return index
    }

    private static func validImage(_ source: String) -> Bool {
        if source.prefix(5).lowercased() == "data:" {
            guard let separator = source.firstIndex(of: ","),
                rasterTypes.contains(source[..<separator].lowercased())
            else { return false }
            let encoded = source[source.index(after: separator)...]
            return !encoded.isEmpty && Data(base64Encoded: String(encoded)) != nil
        }
        if source.prefix(4).lowercased() == "cid:" {
            guard source.utf8.count <= 1024, let value = source.dropFirst(4).removingPercentEncoding else {
                return false
            }
            return !value.isEmpty && value.utf8.allSatisfy { (33...126).contains($0) && $0 != 60 && $0 != 62 }
        }
        return ReaderImages.remoteURL(source) != nil
    }

    private static func attributes(_ first: xmlAttrPtr?) -> [String: String]? {
        var fields: [String: String] = [:]
        var attribute = first
        while let current = attribute?.pointee {
            guard fields.count < 96, let name = current.name else { return nil }
            fields[String(cString: name)] = current.children?.pointee.content.map { String(cString: $0) } ?? ""
            attribute = current.next
        }
        return fields
    }

    private static func field(_ key: String, _ value: String) -> String {
        " \(key)=\"\(escape(value).replacingOccurrences(of: "\"", with: "&quot;", options: .literal))\""
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;", options: .literal)
            .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
            .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
    }

    private static func validID(_ value: String) -> Bool {
        (1...256).contains(value.utf8.count) && !value.contains(where: \.isWhitespace)
            && value.rangeOfCharacter(from: WireHeaders.unsafeCharacters) == nil
    }

    private static func validLink(_ value: String) -> Bool {
        if value.hasPrefix("#") {
            guard value.utf8.count <= 1024, let fragment = value.dropFirst().removingPercentEncoding else {
                return false
            }
            return value == "#" || validID(fragment)
        }
        return ReaderLink.destination(value) != nil
    }

    private mutating func allowed(_ key: String, value: String, tag: String) -> Bool {
        switch key {
        case "href": return tag == "a" && Self.validLink(value)
        case "id": return Self.validID(value)
        case "lang": return value.wholeMatch(of: languagePattern) != nil
        case "dir": return ["ltr", "rtl", "auto"].contains(value.lowercased())
        case "role": return ["presentation", "none", "img"].contains(value.lowercased())
        case "class", "title", "aria-label": return value.utf8.count <= 2048
        case "alt": return tag == "img" && value.utf8.count <= 2048
        default: return presentation(key, value: value, tag: tag)
        }
    }

    private mutating func presentation(_ key: String, value: String, tag: String) -> Bool {
        guard value.utf8.count <= 128 else { return false }
        let keyword = value.lowercased()
        switch key {
        case "align": return ["left", "right", "center", "justify"].contains(keyword)
        case "valign": return ["top", "middle", "bottom", "baseline"].contains(keyword)
        case "width", "height":
            if value.last == "%" { return UInt(value.dropLast()).map { $0 <= 100 } ?? false }
            return UInt(value).map { $0 <= 4096 } ?? false
        case "cellspacing", "cellpadding", "border", "colspan", "rowspan", "span":
            return UInt(value).map { $0 <= 128 } ?? false
        case "bgcolor", "color":
            return value.wholeMatch(of: colorPattern) != nil
        case "scope": return ["row", "col", "rowgroup", "colgroup"].contains(keyword)
        default: return typography(key, value: value, tag: tag)
        }
    }

    private mutating func typography(_ key: String, value: String, tag: String) -> Bool {
        switch key {
        case "start", "value": return ["ol", "li"].contains(tag) && Int32(value) != nil
        case "type":
            return ["ol", "ul", "li"].contains(tag)
                && ["1", "a", "i", "disc", "circle", "square"].contains(value.lowercased())
        case "face": return tag == "font"
        case "size": return tag == "font" && value.wholeMatch(of: fontSizePattern) != nil
        default: return false
        }
    }

    private static let rasterTypes: Set<String> = [
        "data:image/png;base64", "data:image/jpeg;base64", "data:image/gif;base64", "data:image/webp;base64",
    ]
    private static let excluded: Set<String> = [
        "script", "title", "base", "meta", "link", "iframe", "frame", "frameset", "object", "embed", "svg", "math",
        "template", "video", "audio", "canvas", "noscript", "noembed", "noframes", "applet", "source", "track",
        "input", "select", "textarea", "datalist", "dialog", "xmp", "plaintext",
    ]
    private static let void: Set<String> = ["hr", "br", "wbr", "img", "col"]
    private static let blocks: Set<String> = [
        "div", "p", "section", "article", "aside", "main", "header", "footer", "nav", "address", "center", "blockquote",
        "pre", "figure", "figcaption", "ol", "ul", "li", "dl", "dt", "dd", "h1", "h2", "h3", "h4", "h5", "h6", "br",
        "hr",
        "table", "caption", "thead", "tbody", "tfoot", "tr", "th", "td",
    ]
    private static let allowed: Set<String> = blocks.union(void).union([
        "span", "a", "b", "strong", "i", "em", "s", "strike", "del", "ins", "u", "sub", "sup", "small", "mark", "code",
        "samp", "kbd", "var", "tt", "abbr", "cite", "q", "time", "bdi", "bdo", "font", "colgroup", "ruby", "rt", "rp",
    ])
}
