import Foundation

public enum GmailError: Error, Equatable {
    case browser, timedOut, cancelled, denied, workspacePolicy, invalidClient, exchange, refresh, missingRefresh
    case missingRead, missingSend, missingPermissions, apiDisabled, quota, network, unavailable
    case profile, inbox, send, unauthorized

    public var message: String {
        switch self {
        case .browser: "Couldn’t start Google sign-in in your browser. Try again."
        case .timedOut: "Google sign-in timed out. Try again."
        case .cancelled: "Google sign-in cancelled."
        case .denied: "Google access wasn’t granted. Sign in again to approve Gmail access."
        case .workspacePolicy: "Workspace blocked Gmail access. Ask your administrator to review this OAuth client."
        case .invalidClient: "Google rejected this OAuth client. Choose a current Desktop app JSON file."
        case .exchange: "Google couldn’t finish sign-in. Start again with a new browser approval."
        case .refresh: "Google couldn’t renew access. Reconnect your Gmail account."
        case .missingRefresh: "Google didn’t grant offline access. Sign in again and approve access."
        case .missingRead: "Gmail read access is missing. Sign in again and select both Gmail permissions."
        case .missingSend: "Gmail send access is missing. Sign in again and select both Gmail permissions."
        case .missingPermissions: "Sign in again and approve both Gmail permissions to read and send mail."
        case .apiDisabled: "Enable the Gmail API in the Google Cloud project that owns this OAuth client."
        case .quota: "Gmail’s request limit was reached. Try again later."
        case .network: "Couldn’t reach Google. Check your connection and try again."
        case .unavailable: "Google is temporarily unavailable. Try again later."
        case .profile: "Couldn’t read your Gmail profile. Check that Gmail is enabled for this account."
        case .inbox: "Google couldn’t load the Gmail inbox. Check Gmail access for this account."
        case .send: "Google denied permission to send. Check Gmail access for this account."
        case .unauthorized: "Google rejected the access token. Sign in to Gmail again."
        }
    }

    public static func authorization(_ code: String) -> Self {
        switch code {
        case "admin_policy_enforced", "org_internal": .workspacePolicy
        case "access_denied": .denied
        case "invalid_client", "unauthorized_client", "deleted_client", "redirect_uri_mismatch": .invalidClient
        default: .exchange
        }
    }

    static func token(_ body: Data, status: Int, renewing: Bool) -> Self {
        struct Rejection: Decodable { let error: String }
        if status == 429 { return .quota }
        if status >= 500 { return .unavailable }
        let rejection = try? JSONDecoder().decode(Rejection.self, from: body)
        let reason = authorization(rejection?.error ?? "")
        return reason == .exchange && renewing ? .refresh : reason
    }

    static func api(_ body: Data, status: Int, fallback: Self) -> Self {
        if status == 429 { return .quota }
        if status >= 500 { return .unavailable }
        if status == 401 { return .unauthorized }
        guard status == 403, let error = try? JSONDecoder().decode(APIRejection.self, from: body).error else {
            return fallback
        }
        return error.reasons.lazy.compactMap(classify).first ?? fallback
    }

    private static func classify(_ reason: String) -> Self? {
        switch reason {
        case "SERVICE_DISABLED", "accessNotConfigured": .apiDisabled
        case "domainPolicy", "admin_policy_enforced": .workspacePolicy
        case "insufficientPermissions", "ACCESS_TOKEN_SCOPE_INSUFFICIENT": .missingPermissions
        case "rateLimitExceeded", "dailyLimitExceeded", "userRateLimitExceeded", "quotaExceeded",
            "RATE_LIMIT_EXCEEDED", "QUOTA_EXCEEDED":
            .quota
        default: nil
        }
    }

}

private struct APIRejection: Decodable {
    struct Detail: Decodable { let reason: String? }
    struct Issue: Decodable {
        let errors: [Detail]?
        let details: [Detail]?

        var reasons: [String] { ((details ?? []) + (errors ?? [])).compactMap(\.reason) }
    }
    let error: Issue
}
