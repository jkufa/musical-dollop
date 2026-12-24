import Foundation

public enum ReaderLink {
    public static func destination(_ value: String) -> URL? {
        guard value.utf8.count <= 8192, !value.contains(where: \.isWhitespace),
            let decoded = value.removingPercentEncoding,
            decoded.rangeOfCharacter(from: WireHeaders.unsafeCharacters) == nil,
            !decoded.utf8.contains(92), !decoded.unicodeScalars.contains(where: \.properties.isBidiControl),
            let parts = URLComponents(string: value),
            parts.user == nil, parts.password == nil, let scheme = parts.scheme?.lowercased()
        else { return nil }
        switch scheme {
        case "https", "http":
            guard let host = parts.encodedHost, validHost(host),
                parts.rangeOfPort == nil || (1...65535).contains(parts.port ?? 0)
            else { return nil }
        case "mailto":
            guard parts.host == nil, parts.fragment == nil, validRecipients(parts.path),
                validFields(parts.queryItems ?? [])
            else { return nil }
        default: return nil
        }
        return parts.url
    }

    private static func validHost(_ host: String) -> Bool {
        guard (1...254).contains(host.utf8.count) else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") {
            var address = in6_addr()
            return inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &address) == 1
        }
        let name = host.hasSuffix(".") ? host.dropLast() : host[...]
        return !name.isEmpty
            && name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
                label.wholeMatch(of: /[A-Za-z0-9-]{1,63}/) != nil && !label.hasPrefix("-") && !label.hasSuffix("-")
            }
    }

    private static func validRecipients(_ path: String) -> Bool {
        let recipients = path.split(separator: ",", maxSplits: 10, omittingEmptySubsequences: false)
        return recipients.count <= 10
            && recipients.allSatisfy { recipient in
                recipient.wholeMatch(of: /[A-Za-z0-9._+\-]+@[A-Za-z0-9.\-]+/) != nil
                    && WireAddress.valid(String(recipient))
            }
    }

    private static func validFields(_ fields: [URLQueryItem]) -> Bool {
        let names = fields.map { $0.name.lowercased() }
        return names.count <= 2 && Set(names).count == names.count && Set(names).isSubset(of: ["subject", "body"])
            && fields.allSatisfy { $0.value != nil }
    }
}
