import CoreFoundation
import Foundation

struct WireHeaders {
    static let unsafeCharacters = CharacterSet(charactersIn: "\u{0}"..."\u{1F}")
        .union(CharacterSet(charactersIn: "\u{7F}"..."\u{9F}")).union(.newlines)

    let values: [String: String]
    let body: Data

    init(_ raw: String) throws {
        try self.init(Data(raw.utf8))
    }

    init(_ raw: Data) throws {
        guard raw.count <= 12_000_000 else { throw MailStoreError.malformed }
        let prefix = raw.prefix(65_540)
        let end: Int
        if prefix.starts(with: [13, 10]) || prefix.first == 10 {
            end = prefix.startIndex
            body = raw.dropFirst(prefix.first == 13 ? 2 : 1)
        } else {
            let breaks = [prefix.range(of: Data([10, 13, 10])), prefix.range(of: Data([10, 10]))]
            guard let separator = breaks.compactMap(\.self).min(by: { $0.lowerBound < $1.lowerBound })
            else { throw MailStoreError.malformed }
            end = separator.lowerBound - (prefix[separator.lowerBound - 1] == 13 ? 1 : 0)
            body = raw[separator.upperBound...]
        }
        let bytes = raw[..<end]
        guard bytes.count <= 65_536,
            let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
        else { throw MailStoreError.malformed }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: " ")
            .replacingOccurrences(of: "\n\t", with: " ")
        guard !lines.utf8.contains(13) else { throw MailStoreError.malformed }
        values = try Self.fields(lines)
    }

    private static func fields(_ lines: String) throws -> [String: String] {
        var fields: [String: String] = [:]
        let unfolded = lines.split(separator: "\n", maxSplits: 1024)
        guard unfolded.count <= 1024 else { throw MailStoreError.malformed }
        for line in unfolded {
            guard let colon = line.firstIndex(of: ":") else { throw MailStoreError.malformed }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "to" || name == "cc" {
                fields[name] = fields[name].map { $0 + ", " + value } ?? value
            } else if fields[name] == nil {
                fields[name] = value
            } else if name == "from" || name == "reply-to" || name.hasPrefix("content-") {
                throw MailStoreError.malformed
            }
        }
        return fields
    }

    subscript(_ name: String) -> String { values[name] ?? "" }

    static func parameter(_ name: String, in header: String) -> String? {
        var quoted = false
        var escaped = false
        let parts = header.split { character in
            if !escaped && character == "\"" { quoted.toggle() }
            escaped = quoted && !escaped && character == "\\"
            return !quoted && character == ";"
        }
        for part in parts.dropFirst() {
            let field = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard field.first?.trimmingCharacters(in: .whitespaces).lowercased() == name else { continue }
            guard field.count == 2 else { return "" }
            let value = field[1].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\"") {
                return String(value.dropFirst().dropLast())
            }
            return value
        }
        return nil
    }

    static func encoding(_ charset: String) -> String.Encoding? {
        let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard encoding != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
    }

    static func text(_ data: Data, charset: String) throws -> String {
        guard let encoding = encoding(charset), let value = String(data: data, encoding: encoding)
        else { throw MailStoreError.malformed }
        return value
    }

    static func decoded(_ field: String) -> String {
        let matches = field.matches(of: /=\?([^?\s]{1,64})\?([bBqQ])\?([^?\s]{1,512})\?=/)
        var result = ""
        var index = field.startIndex
        for match in matches {
            let gap = field[index..<match.range.lowerBound]
            if index == field.startIndex || !gap.allSatisfy(\.isWhitespace) { result += gap }
            let encoding = match.2.lowercased() == "b" ? "base64" : "quoted-printable"
            let content = encoding == "base64" ? String(match.3) : match.3.replacingOccurrences(of: "_", with: " ")
            let decoded = try? text(
                MessageContent.transfer(Data(content.utf8), encoding: encoding), charset: String(match.1))
            result += decoded ?? String(match.0)
            index = match.range.upperBound
        }
        result += field[index...]
        return result.components(separatedBy: unsafeCharacters).joined(separator: " ")
    }

    static func messageIDs(_ field: String) -> [String] {
        field.matches(of: /<[!-;=?-~]{1,254}>/).map { String($0.0) }
    }
}

struct WireAddress {
    let name: String
    let address: String

    init?(_ input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard !input.contains(where: \.isNewline) else { return nil }
        let token: String
        if let start = trimmed.firstIndex(of: "<"), trimmed.hasSuffix(">") {
            let prefix = trimmed[..<start].trimmingCharacters(in: .whitespaces)
            guard !prefix.contains(">"), !prefix.contains("@") || prefix.hasPrefix("\"") && prefix.hasSuffix("\"")
            else { return nil }
            token = String(trimmed[trimmed.index(after: start)...].dropLast())
            name = WireHeaders.decoded(prefix.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
        } else {
            token = trimmed
            name = ""
        }
        guard Self.valid(token) else { return nil }
        address = token
    }

    static func valid(_ address: String) -> Bool {
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard address.utf8.count <= 254, address.utf8.allSatisfy({ (33...126).contains($0) }), parts.count == 2,
            (1...64).contains(parts[0].utf8.count),
            !parts[0].hasPrefix("."), !parts[0].hasSuffix("."), !parts[0].contains(".."),
            parts[0].wholeMatch(of: /[A-Za-z0-9.!#$%&'*+\-\x2f=?^_\x60{|}~]+/) != nil
        else { return false }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return labels.count > 1
            && labels.allSatisfy { label in
                (1...63).contains(label.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.wholeMatch(of: /[A-Za-z0-9-]+/) != nil
            }
    }

    static func split(_ field: String) -> [String] {
        var quoted = false
        var escaped = false
        var start = field.startIndex
        var result: [String] = []
        for index in field.indices {
            let character = field[index]
            if !escaped && character == "\"" { quoted.toggle() }
            if !quoted && (character == "," || character == ";") {
                result.append(String(field[start..<index]))
                start = field.index(after: index)
            }
            escaped = !escaped && character == "\\"
        }
        result.append(String(field[start...]))
        return result
    }
}
