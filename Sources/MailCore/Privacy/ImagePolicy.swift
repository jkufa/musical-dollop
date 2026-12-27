import CryptoKit
import Foundation

public enum ImageDecision: String, Codable, Sendable {
    case fetch
    case tracker
    case personal
}

public struct ImagePolicy: Equatable, Sendable {
    private var forms: AddressForms

    public init(recipients: [String]) {
        let addresses = recipients.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains("@") }
        forms = AddressForms(addresses.flatMap { [$0, $0.lowercased()] }.flatMap(Self.forms))
    }

    func recognizing(_ recipient: String?) -> ImagePolicy {
        recipient.map { union(ImagePolicy(recipients: [$0])) } ?? self
    }

    func union(_ other: ImagePolicy) -> ImagePolicy {
        if covers(other) { return self }
        var union = self
        union.add(other)
        return union
    }

    func covers(_ other: ImagePolicy) -> Bool { other.forms.isSubset(of: forms) }

    mutating func add(_ other: ImagePolicy) { forms.formUnion(other.forms) }

    private static func forms(of address: String) -> [String] {
        let bytes = Data(address.utf8)
        let encoded = bytes.base64EncodedString().trimmingCharacters(in: ["="]).lowercased()
        let webSafe = encoded.replacing("+", with: "-").replacing("/", with: "_")
        let digests: [any Sequence<UInt8>] = [
            Insecure.MD5.hash(data: bytes), Insecure.SHA1.hash(data: bytes), SHA256.hash(data: bytes),
        ]
        return [address.lowercased(), encoded, webSafe] + digests.map(hex)
    }

    public func decisions(for html: ReaderHTML) -> [String: ImageDecision] {
        Dictionary(
            html.images.enumerated().compactMap { index, source in
                RemoteImage(source).map { ($0.key, decision(for: $0, invisible: html.invisibleImages.contains(index))) }
            },
            uniquingKeysWith: { first, second in first == .tracker ? second : first })
    }

    public static func trackers(in html: ReaderHTML) -> Set<Int> {
        Set(
            html.images.indices.filter { index in
                RemoteImage(html.images[index])?.isTracker(invisible: html.invisibleImages.contains(index)) == true
            })
    }

    func decision(for image: RemoteImage, invisible: Bool) -> ImageDecision {
        if image.isTracker(invisible: invisible) { return .tracker }
        let isNamed = image.queryNames.contains { Self.recipientFields.contains($0) }
        return isNamed || forms.appear(in: image.path.percentDecoded.lowercased()) || forms.appear(in: image.authority)
            ? .personal : .fetch
    }

    static func hex(_ bytes: any Sequence<UInt8>) -> String {
        bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }

    private static let recipientFields: Set<String> = [
        "email", "e-mail", "email_id", "recipient", "recipient_id", "rcpt", "subscriber", "subscriber_id", "contact_id",
        "user_id", "uid", "mc_eid",
    ]
}

public struct RemoteImage: Hashable, Sendable {
    public let key: String
    public let authority: String
    public let path: String
    let queryNames: [String]

    public init?(_ source: String) {
        guard let url = ReaderLink.destination(source), url.scheme?.lowercased() == "https",
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let host = parts.encodedHost?.lowercased(), parts.port == nil || parts.port == 443
        else { return nil }
        authority = host
        let base = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        path = parts.percentEncodedQuery.map { "\(base)?\($0)" } ?? base
        key = "https://\(authority)\(path)"
        queryNames = (parts.percentEncodedQuery ?? "").split(separator: "&").map { field in
            String(field.prefix { $0 != "=" }).percentDecoded.lowercased()
        }
    }

    func isTracker(invisible: Bool) -> Bool {
        invisible || path.percentDecoded.lowercased().contains(Self.openPixel)
    }

    private static var openPixel: Regex<Substring> {
        /\/(?:wf|track|trk|email|e)\/open(?:[\/.?]|$)|\/(?:open|pixel|beacon|o)\.(?:gif|png|php|aspx)(?:\?|$)/
    }
}
