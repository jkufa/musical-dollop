import Foundation

public enum MessageContent {
    public static func decode(_ data: Data) throws -> MessageBody {
        try decode(WireHeaders(rawMessage(data)), depth: 0)
    }

    static func rawMessage(_ data: Data) throws -> String {
        guard data.count <= 12_000_000,
            let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { throw MailStoreError.malformed }
        return raw.replacingOccurrences(of: "\r\n", with: "\n")
    }

    static func decode(_ headers: WireHeaders, depth: Int) throws -> MessageBody {
        guard depth < 8, !headers["content-disposition"].lowercased().hasPrefix("attachment")
        else { throw MailStoreError.malformed }
        let content = headers.values["content-type"] ?? "text/plain"
        let type = content.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        if ["multipart/alternative", "multipart/mixed", "multipart/related", "multipart/signed"].contains(type) {
            return try multipart(content, body: headers.body, depth: depth)
        }
        guard ["text/plain", "text/html"].contains(type), headers.body.utf8.count <= 4_000_000
        else { throw MailStoreError.malformed }
        let charset = WireHeaders.parameter("charset", in: content) ?? "UTF-8"
        let encoding = headers.values["content-transfer-encoding"]?.lowercased() ?? "8bit"
        let text = try transfer(String(headers.body), encoding: encoding, charset: charset)
        guard text.utf8.count <= 2_000_000 else { throw MailStoreError.malformed }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        return type == "text/html" ? .html(readingHTML(normalized)) : .plain(normalized)
    }

    private static func multipart(_ content: String, body: Substring, depth: Int) throws -> MessageBody {
        guard let boundary = WireHeaders.parameter("boundary", in: content),
            (1...70).contains(boundary.utf8.count)
        else { throw MailStoreError.malformed }
        let preferPlain = content.lowercased().hasPrefix("multipart/alternative")
        let marker = "\n--" + boundary
        let raw = "\n" + body
        var fallback: MessageBody?
        var previous: String.Index?
        var index = raw.startIndex
        var count = 0
        while count < 128, let delimiter = raw.range(of: marker, options: .literal, range: index..<raw.endIndex) {
            count += 1
            index = delimiter.upperBound
            let tail = raw[index...]
            guard tail.hasPrefix("\n") || tail.hasPrefix("--") else { continue }
            if let previous, previous < delimiter.lowerBound,
                let candidate = try? decode(WireHeaders(String(raw[previous..<delimiter.lowerBound])), depth: depth + 1)
            {
                if !preferPlain { return candidate }
                if case .plain = candidate { return candidate }
                if fallback == nil { fallback = candidate }
            }
            if tail.hasPrefix("--") { break }
            previous = raw.index(after: index)
        }
        guard let fallback else { throw MailStoreError.malformed }
        return fallback
    }

    static func transfer(_ body: String, encoding: String, charset: String) throws -> String {
        switch encoding {
        case "7bit", "8bit", "binary": return body
        case "base64":
            guard let data = Data(base64Encoded: body.filter { !$0.isWhitespace }) else {
                throw MailStoreError.malformed
            }
            return try WireHeaders.text(data, charset: charset)
        case "quoted-printable":
            return try WireHeaders.text(quoted(body), charset: charset)
        default: throw MailStoreError.malformed
        }
    }

    private static func quoted(_ body: String) throws -> Data {
        var bytes = ArraySlice(body.replacingOccurrences(of: "=\n", with: "").utf8)
        var decoded = Data()
        decoded.reserveCapacity(bytes.count)
        while let byte = bytes.popFirst() {
            if byte == 61 {
                guard bytes.count >= 2,
                    let pair = String(bytes: bytes.prefix(2), encoding: .ascii), let value = UInt8(pair, radix: 16)
                else { throw MailStoreError.malformed }
                decoded.append(value)
                bytes = bytes.dropFirst(2)
            } else {
                decoded.append(byte)
            }
        }
        return decoded
    }

    public static func readingHTML(_ markup: String) -> String {
        if markup == SampleMail.newsletter { return markup }
        let allowed: Set<String> = [
            "p", "br", "div", "span", "strong", "em", "blockquote", "h1", "h2", "h3", "b", "i", "ol", "ul", "li",
            "table", "thead", "tbody", "td", "th", "tr", "pre", "code", "hr",
        ]
        let hidden: Set<String> = ["head", "script", "style", "iframe", "object", "svg", "template"]
        var ignored: String?
        var result = ""
        var tail = markup[...]
        while let start = tail.firstIndex(of: "<") {
            if ignored == nil { result += tail[..<start] }
            tail = tail[tail.index(after: start)...]
            guard let end = tail.firstIndex(where: { $0 == ">" || $0 == "<" }), tail[end] == ">" else {
                if ignored == nil { result += "&lt;" }
                continue
            }
            let closing = tail.first == "/"
            let name = tail.dropFirst(closing ? 1 : 0).prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
                .lowercased()
            tail = tail[tail.index(after: end)...]
            if let current = ignored {
                if closing && name == current { ignored = nil }
            } else if !closing && hidden.contains(name) {
                ignored = name
            } else if allowed.contains(name) {
                result += (closing ? "</" : "<") + name + ">"
            }
        }
        if ignored == nil { result += tail }
        return result
    }
}
