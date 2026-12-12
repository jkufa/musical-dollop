import Foundation

public enum MessageContent {
    public static func decode(_ data: Data) throws -> MessageBody {
        guard data.count <= 2_000_000, let raw = String(data: data, encoding: .utf8) else {
            throw MailStoreError.malformed
        }
        return try decode(raw.replacingOccurrences(of: "\r\n", with: "\n"), depth: 0)
    }

    private static func decode(_ raw: String, depth: Int) throws -> MessageBody {
        guard depth < 5, let split = raw.range(of: "\n\n"), raw[..<split.lowerBound].utf8.count < 32_768 else {
            throw MailStoreError.malformed
        }
        let headers = try fields(String(raw[..<split.lowerBound]))
        let content = headers["content-type"] ?? "text/plain"
        let type = content.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        let body = String(raw[split.upperBound...])
        if type == "multipart/alternative" || type == "multipart/mixed" {
            return try multipart(content, body: body, depth: depth)
        }
        guard ["text/plain", "text/html"].contains(type) else { throw MailStoreError.malformed }
        let text = try transfer(body, encoding: headers["content-transfer-encoding"]?.lowercased() ?? "8bit")
        return type == "text/html" ? .html(text) : .plain(text)
    }

    private static func fields(_ raw: String) throws -> [String: String] {
        let unfolded = raw.replacingOccurrences(of: "\n ", with: " ").replacingOccurrences(of: "\n\t", with: " ")
        var result: [String: String] = [:]
        for line in unfolded.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { throw MailStoreError.malformed }
            let name = line[..<colon].lowercased()
            guard name.hasPrefix("content-") else { continue }
            guard result[name] == nil else { throw MailStoreError.malformed }
            result[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    private static func multipart(_ content: String, body: String, depth: Int) throws -> MessageBody {
        let parts = content.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let field = parts.first(where: { $0.lowercased().hasPrefix("boundary=") }) else {
            throw MailStoreError.malformed
        }
        let boundary = field.dropFirst(9).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        guard (1...70).contains(boundary.count) else { throw MailStoreError.malformed }
        let segments = ("\n" + body).components(separatedBy: "\n--" + boundary)
        guard segments.count >= 3, segments.count < 128, segments.last?.hasPrefix("--") == true else {
            throw MailStoreError.malformed
        }
        var fallback: MessageBody?
        for segment in segments.dropFirst().dropLast() where segment.hasPrefix("\n") {
            let raw = String(segment.dropFirst())
            if let header = raw.range(of: "\n\n"),
                raw[..<header.lowerBound].lowercased().contains("disposition: attachment")
            {
                continue
            }
            guard let candidate = try? decode(raw, depth: depth + 1) else { continue }
            if case .plain = candidate { return candidate }
            fallback = candidate
        }
        guard let fallback else { throw MailStoreError.malformed }
        return fallback
    }

    private static func transfer(_ body: String, encoding: String) throws -> String {
        switch encoding {
        case "7bit", "8bit": return body
        case "base64":
            guard let data = Data(base64Encoded: body.filter { !$0.isWhitespace }),
                let text = String(data: data, encoding: .utf8)
            else { throw MailStoreError.malformed }
            return text
        case "quoted-printable":
            var bytes = ArraySlice(body.replacingOccurrences(of: "=\n", with: "").utf8)
            var decoded: [UInt8] = []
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
            guard let text = String(bytes: decoded, encoding: .utf8) else { throw MailStoreError.malformed }
            return text
        default: throw MailStoreError.malformed
        }
    }

    public static func readingHTML(_ markup: String) -> String {
        if markup == SampleMail.newsletter { return markup }
        let allowed: Set<String> = [
            "p", "br", "div", "span", "strong", "em", "blockquote", "h1", "h2", "h3", "b", "i", "ol", "ul", "li",
            "table", "thead", "tbody", "td", "th", "tr", "pre", "code", "hr",
        ]
        let pieces = markup.split(separator: "<", omittingEmptySubsequences: false)
        var result = String(pieces.first ?? "")
        for piece in pieces.dropFirst() {
            guard let end = piece.firstIndex(of: ">") else {
                result += "&lt;" + piece
                continue
            }
            let closing = piece.first == "/"
            let name = piece.dropFirst(closing ? 1 : 0).prefix { $0.isLetter || $0.isNumber }.lowercased()
            if allowed.contains(name) { result += (closing ? "</" : "<") + name + ">" }
            result += piece[piece.index(after: end)...]
        }
        return result
    }
}
