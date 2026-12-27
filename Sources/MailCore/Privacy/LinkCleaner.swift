import Foundation

public enum LinkCleaner {
    private struct Field {
        let raw: Substring
        let name: String
        let value: String

        init(_ raw: Substring) {
            self.raw = raw
            name = String(raw.prefix { $0 != "=" }).percentDecoded.lowercased()
            value = String(raw.drop { $0 != "=" }.dropFirst()).percentDecoded
        }

        var isTracking: Bool {
            ["utm_", "bsft_"].contains(where: name.hasPrefix) || trackingFields.contains(name)
        }

        var isProof: Bool {
            guard !trackingFields.contains(name) else { return false }
            return proofFields.contains(name) || value.hasPrefix("eyJ")
                || ["x-amz-", "x-goog-", "oauth_"].contains(where: name.hasPrefix)
                || ["signature", "hmac", "token", "digest", "nonce", "expir"].contains(where: name.contains)
                || ["_sig", "-sig", "_hash", "-hash"].contains(where: name.hasSuffix)
        }
    }

    public static func clean(_ url: URL) -> URL {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let query = parts.percentEncodedQuery
        else { return url }
        let fields = query.split(separator: "&", omittingEmptySubsequences: false).map(Field.init)
        let kept = fields.filter { !$0.isTracking }
        let place = [parts.host ?? "", parts.percentEncodedPath.percentDecoded]
        let action =
            place + [(parts.percentEncodedFragment ?? "").percentDecoded] + kept.flatMap { [$0.name, $0.value] }
        guard kept.count < fields.count, !fields.contains(where: \.isProof), !isRedirect(place, kept),
            !action.contains(where: performsAction)
        else { return url }
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.map(\.raw).joined(separator: "&")
        return parts.url.flatMap { ReaderLink.destination($0.absoluteString) } ?? url
    }

    private static func isRedirect(_ place: [String], _ fields: [Field]) -> Bool {
        let steps = place[1].lowercased().split(separator: "/").map(String.init)
        return place[0].lowercased().contains(/^(?:clicks?|links?|track(?:ing)?|trk|email|go|url)\d*\./)
            || steps.contains(where: redirectSteps.contains) || fields.contains { $0.value.contains("://") }
    }

    private static func performsAction(_ text: String) -> Bool {
        let plain = text.lowercased().filter { !"-_+ ".contains($0) }
        return actions.contains(where: plain.contains)
    }

    private static let trackingFields: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "igshid", "mc_cid",
        "mc_eid", "mkt_tok", "_hsenc", "_hsmi", "hsctatracking", "vero_id", "vero_conv", "oly_anon_id", "oly_enc_id",
        "ck_subscriber_id", "_kx", "ml_subscriber", "ml_subscriber_hash", "trk_contact", "trk_msg", "trk_module",
        "trk_sid", "wickedid", "rb_clickid", "s_cid",
    ]
    private static let proofFields: Set<String> = [
        "sig", "sign", "signed", "mac", "hash", "checksum", "md5", "sha256", "auth", "authkey", "jwt", "key",
        "key-pair-id", "policy", "exp", "code", "state", "otp", "ticket", "secret", "session",
    ]
    private static let redirectSteps: Set<String> = [
        "click", "clicks", "redirect", "redir", "track", "tracking", "trk", "cl0",
    ]
    private static let actions = [
        "unsub", "optout", "optin", "preferences", "confirm", "verif", "reset", "invit", "login", "logout", "signin",
        "signup", "password", "magic", "activat", "sso", "oauth", "saml", "leave", "remov", "delet", "subscri",
        "cancel",
        "manage", "settings", "approv", "accept", "declin", "rsvp", "register", "claim", "redeem",
    ]
}
