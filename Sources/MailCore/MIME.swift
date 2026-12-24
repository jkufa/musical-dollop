import Foundation

public enum MessageContent {
    struct Decoded {
        let body: MessageBody
        let bodyText: String?
        let inlineImages: [String: Data]?
        fileprivate let recovered: Bool
    }

    public static func decode(_ data: Data) throws -> MessageBody {
        guard let message = decode(try WireHeaders(data)) else { throw MailStoreError.malformed }
        return message.body
    }

    static func decode(_ headers: WireHeaders) -> Decoded? {
        var decoder = MIMEDecoder()
        return decoder.read(headers)
    }

    static func transfer(_ body: Data, encoding: String) throws -> Data {
        switch encoding {
        case "7bit", "8bit", "binary": return body
        case "base64":
            let encoded = body.filter { $0 != 9 && $0 != 10 && $0 != 13 && $0 != 32 }
            guard !encoded.suffix(3).elementsEqual([61, 61, 61]), let data = Data(base64Encoded: encoded)
            else { throw MailStoreError.malformed }
            return data
        case "quoted-printable":
            let result = quoted(body)
            guard !result.recovered else { throw MailStoreError.malformed }
            return result.data
        default: throw MailStoreError.malformed
        }
    }

    fileprivate static func quoted(_ body: Data) -> (data: Data, recovered: Bool) {
        var bytes = ArraySlice(body)
        var decoded: [UInt8] = []
        var recovered = false
        decoded.reserveCapacity(bytes.count)
        while let byte = bytes.popFirst() {
            guard byte == 61 else {
                decoded.append(byte)
                continue
            }
            if bytes.count >= 2, let high = hex(bytes[bytes.startIndex]), let low = hex(bytes[bytes.startIndex + 1]) {
                decoded.append(high * 16 + low)
                bytes = bytes.dropFirst(2)
                continue
            }
            let tail = bytes.drop(while: { $0 == 32 || $0 == 9 })
            if tail.startIndex != bytes.startIndex { recovered = true }
            if tail.starts(with: [13, 10]) {
                bytes = tail.dropFirst(2)
            } else if tail.first == 10 {
                bytes = tail.dropFirst()
            } else {
                recovered = true
                decoded.append(byte)
            }
        }
        return (Data(decoded), recovered)
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: nil
        }
    }
}

private struct MIMEDecoder {
    typealias Decoded = MessageContent.Decoded
    private var remainingParts = 256

    mutating func read(_ part: WireHeaders, depth: Int = 0, resources: [MIMEResource] = []) -> Decoded? {
        guard depth < 8, !part["content-disposition"].lowercased().hasPrefix("attachment") else { return nil }
        let type = part.mediaType
        if type == "text/html" || type == "text/plain" {
            return text(part, html: type == "text/html", resources: resources)
        }
        guard type.hasPrefix("multipart/"), type != "multipart/encrypted", type != "multipart/digest",
            let sections = part.sections(limit: min(127, remainingParts))
        else { return nil }
        remainingParts -= sections.count
        switch type {
        case "multipart/related":
            let children = sections.map { return try? WireHeaders($0) }
            guard let root = part.root(in: children) else { return nil }
            return read(
                root, depth: depth + 1, resources: resources + children.compactMap { MIMEResource($0, related: true) })
        case "multipart/signed", "multipart/report":
            guard let first = sections.first, let root = try? WireHeaders(first) else { return nil }
            return read(root, depth: depth + 1, resources: resources)
        case "multipart/alternative":
            return alternative(sections, depth: depth + 1, resources: resources)
        default:
            return mixed(sections, depth: depth + 1, resources: resources)
        }
    }

    private mutating func mixed(_ sections: [Data], depth: Int, resources: [MIMEResource]) -> Decoded? {
        let children = sections.compactMap { return try? WireHeaders($0) }
        let available = resources + children.compactMap { MIMEResource($0, related: false) }
        for child in children {
            if let body = read(child, depth: depth, resources: available) { return body }
        }
        return nil
    }

    private mutating func alternative(_ sections: [Data], depth: Int, resources: [MIMEResource]) -> Decoded? {
        var fallback: Decoded?
        for section in sections.reversed() {
            guard let candidate = try? WireHeaders(section),
                let body = read(candidate, depth: depth, resources: resources)
            else { continue }
            if !body.recovered { return body }
            if fallback == nil { fallback = body }
        }
        return fallback
    }

    private func text(_ part: WireHeaders, html: Bool, resources: [MIMEResource]) -> Decoded? {
        guard part.body.count <= 4_000_000, let (string, recovered) = part.decodedText(), string.utf8.count <= 2_000_000
        else { return nil }
        let text = string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if !html {
            guard
                text.unicodeScalars.contains(where: { scalar in
                    !scalar.properties.isWhitespace && !scalar.properties.isDefaultIgnorableCodePoint
                        && !CharacterSet.controlCharacters.contains(scalar)
                })
            else { return nil }
            return Decoded(body: .plain(text), bodyText: nil, inlineImages: nil, recovered: recovered)
        }
        guard let prepared = ReaderHTML.prepare(text) else { return nil }
        let inlineImages = images(for: prepared.images, in: resources)
        guard
            !prepared.text.isEmpty || inlineImages != nil
                || prepared.images.contains(where: { $0.prefix(4).lowercased() != "cid:" })
        else { return nil }
        return Decoded(
            body: .html(prepared.markup), bodyText: prepared.text, inlineImages: inlineImages, recovered: recovered)
    }

    private func images(for sources: [String], in parts: [MIMEResource]) -> [String: Data]? {
        guard !sources.isEmpty, !parts.isEmpty else { return nil }
        let resources = Dictionary(grouping: parts, by: \.name)
        var images: [String: Data] = [:]
        var remaining = 6_000_000
        for source in sources.prefix(64) where source.prefix(4).lowercased() == "cid:" {
            guard let name = String(source.dropFirst(4)).removingPercentEncoding,
                let matches = resources[name], matches.count == 1,
                let data = matches.first?.data, data.count <= remaining
            else { continue }
            images[source] = data
            remaining -= data.count
        }
        return images.isEmpty ? nil : images
    }
}

private final class MIMEResource {
    let name: String
    private let image: WireHeaders?

    init?(_ part: WireHeaders?, related: Bool) {
        guard let part, let name = part.contentID else { return nil }
        self.name = name
        let eligible = related ? part.mediaType.hasPrefix("image/") : part.isInlineRaster
        image = eligible ? part : nil
    }

    private(set) lazy var data: Data? = {
        guard let image, image.body.count <= 4_000_000,
            let bytes = try? image.transferred(), !bytes.isEmpty, bytes.count <= 3_000_000
        else { return nil }
        return bytes.subdata(in: bytes.indices)
    }()
}

extension WireHeaders {
    fileprivate var mediaType: String {
        (values["content-type"] ?? "text/plain").prefix { $0 != ";" }
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    fileprivate var contentID: String? { Self.identifier(self["content-id"]) }

    fileprivate var isInlineRaster: Bool {
        let disposition = self["content-disposition"].prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
        return disposition.lowercased() == "inline"
            && ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mediaType)
    }

    fileprivate static func identifier(_ value: String) -> String? {
        let name = value.hasPrefix("<") && value.hasSuffix(">") ? value.dropFirst().dropLast() : value[...]
        guard !name.isEmpty, name.utf8.allSatisfy({ (33...126).contains($0) && $0 != 60 && $0 != 62 })
        else { return nil }
        return String(name)
    }

    fileprivate func root(in children: [WireHeaders?]) -> WireHeaders? {
        guard let start = Self.parameter("start", in: self["content-type"]) else {
            return children.first.flatMap(\.self)
        }
        guard let name = Self.identifier(start) else { return nil }
        let matches = children.compactMap(\.self).filter { $0.contentID == name }
        return matches.count == 1 ? matches.first : nil
    }

    fileprivate func transferred() throws -> Data {
        try MessageContent.transfer(body, encoding: values["content-transfer-encoding"]?.lowercased() ?? "8bit")
    }

    fileprivate func decodedText() -> (text: String, recovered: Bool)? {
        let bytes: Data
        let recovered: Bool
        if self["content-transfer-encoding"].lowercased() == "quoted-printable" {
            (bytes, recovered) = MessageContent.quoted(body)
        } else {
            guard let data = try? transferred() else { return nil }
            (bytes, recovered) = (data, false)
        }
        let charset = Self.parameter("charset", in: self["content-type"]) ?? "UTF-8"
        let encoding = Self.encoding(charset)
        if let encoding, let value = String(data: bytes, encoding: encoding) { return (value, recovered) }
        if encoding != .utf8, let value = String(data: bytes, encoding: .utf8) { return (value, true) }
        guard encoding != .windowsCP1252 else { return nil }
        return String(data: bytes, encoding: .windowsCP1252).map { ($0, true) }
    }

    fileprivate func sections(limit: Int) -> [Data]? {
        guard limit > 0, let boundary = Self.parameter("boundary", in: self["content-type"]),
            (1...70).contains(boundary.utf8.count), boundary.utf8.allSatisfy({ (32...126).contains($0) })
        else { return nil }
        let marker = Data(("--" + boundary).utf8)
        var sections: [Data] = []
        var start: Int?
        var index = body.startIndex
        for _ in 0..<128 {
            guard let range = body.range(of: marker, in: index..<body.endIndex) else {
                return mediaType == "multipart/related" ? nil : sections
            }
            index = range.upperBound
            guard range.lowerBound == body.startIndex || body[range.lowerBound - 1] == 10 else { continue }
            let closing = body[index...].starts(with: [45, 45])
            let tail = body[(index + (closing ? 2 : 0))...].drop(while: { $0 == 32 || $0 == 9 })
            let newline = tail.starts(with: [13, 10]) ? 2 : (tail.first == 10 ? 1 : 0)
            guard newline > 0 || (closing && tail.isEmpty) else { continue }
            if let start {
                guard sections.count < limit else { return nil }
                var end = max(start, range.lowerBound - 1)
                if end > start && body[end - 1] == 13 { end -= 1 }
                sections.append(body[start..<end])
            }
            if closing { return sections }
            start = tail.startIndex + newline
            index = tail.startIndex + newline
        }
        return nil
    }
}
