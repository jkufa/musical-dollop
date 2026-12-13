import CryptoKit
import Foundation
import Testing

@testable import MailCore

struct GmailTests {
    private struct Fixture {
        let address = "test@example.com"
        let access = UUID().uuidString
        let refresh = UUID().uuidString
        let client = GmailDesktopClient(
            clientID: UUID().uuidString + ".apps.googleusercontent.com", clientSecret: UUID().uuidString)
        var credentials: GmailCredentials { GmailCredentials(address: address, client: client, refreshToken: refresh) }
        var token: Data {
            get throws {
                try JSONSerialization.data(withJSONObject: [
                    "access_token": access, "expires_in": 3600, "refresh_token": refresh,
                    "scope":
                        "https://www.googleapis.com/auth/gmail.readonly https://www.googleapis.com/auth/gmail.send",
                ])
            }
        }
        var config: Data { get throws { try JSONEncoder().encode(["installed": client]) } }
    }

    private actor Transport: GmailTransport {
        private let reply: @Sendable (URLRequest) throws -> (Data, Int)
        private(set) var paths: [String] = []

        init(_ reply: @escaping @Sendable (URLRequest) throws -> (Data, Int)) {
            self.reply = reply
        }

        func execute(_ request: URLRequest) throws -> (Data, Int) {
            paths.append(request.url?.path ?? "")
            return try reply(request)
        }
    }

    @Test func authorizationBindsClientStateAndPKCEToLoopback() async throws {
        let fixture = Fixture()
        let grant = try GmailAuthorization(configuration: fixture.config)
        let second = try GmailAuthorization(configuration: fixture.config)
        #expect(grant.state != second.state)
        let url = try grant.authorizationURL(port: 31889)
        #expect(url.host == "accounts.google.com")
        #expect(url.scheme == "https")
        #expect(!url.absoluteString.contains(fixture.client.clientSecret))
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let fields = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        #expect(fields["state"] == grant.state)
        #expect(fields["redirect_uri"] == "http://127.0.0.1:31889/")
        #expect(fields["code_challenge_method"] == "S256")
        let code = UUID().uuidString + "/+="
        let mock = Transport { request in
            if request.url?.host == "oauth2.googleapis.com" {
                let data = try #require(request.httpBody)
                let text = try #require(String(data: data, encoding: .utf8))
                let form = try #require(URLComponents(string: "?" + text)?.queryItems)
                let values = Dictionary(uniqueKeysWithValues: form.map { ($0.name, $0.value ?? "") })
                let verifier = try #require(values["code_verifier"])
                #expect(fields["code_challenge"] == Data(SHA256.hash(data: Data(verifier.utf8))).gmailBase64)
                #expect(values["redirect_uri"] == fields["redirect_uri"])
                #expect(values["code"] == code)
                return (try fixture.token, 200)
            }
            #expect(request.url?.absoluteString == "https://gmail.googleapis.com/gmail/v1/users/me/profile")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + fixture.access)
            return (try JSONEncoder().encode(["emailAddress": fixture.address]), 200)
        }
        let credentials = try await grant.exchange(code: code, port: 31889, transport: mock)
        #expect(credentials.address == fixture.address)
        #expect(credentials.refreshToken == fixture.refresh)
        #expect(throws: ProviderError.configuration) {
            try GmailAuthorization(configuration: JSONEncoder().encode(["web": fixture.client]))
        }
    }

    @Test func incompleteAuthorizationsStopBeforeProfileLookup() async throws {
        let fixture = Fixture()
        let grant = try GmailAuthorization(configuration: fixture.config)
        let cases: [([String], GmailError)] = [
            (["gmail.readonly"], .missingSend), (["gmail.send"], .missingRead),
            ([], .missingPermissions), (["gmail.readonly", "gmail.send"], .missingRefresh),
        ]
        for (scopes, expected) in cases {
            let mock = Transport { _ in
                var response: [String: Any] = [
                    "access_token": fixture.access, "expires_in": 3600,
                    "scope": scopes.map { "https://www.googleapis.com/auth/" + $0 }.joined(separator: " "),
                ]
                if expected != .missingRefresh { response["refresh_token"] = fixture.refresh }
                return (try JSONSerialization.data(withJSONObject: response), 200)
            }
            await #expect(throws: expected) {
                try await grant.exchange(code: UUID().uuidString, port: 31889, transport: mock)
            }
            #expect(await mock.paths == ["/token"])
        }
    }

    @Test(arguments: ["errors", "details"])
    func recognizesGoogleCloudAndWorkspaceFailuresWithoutEchoingPayloads(field: String) async throws {
        let fixture = Fixture()
        let grant = try GmailAuthorization(configuration: fixture.config)
        let cases: [(String, GmailError)] = [
            ("SERVICE_DISABLED", .apiDisabled), ("accessNotConfigured", .apiDisabled),
            ("domainPolicy", .workspacePolicy), ("userRateLimitExceeded", .quota),
            ("ACCESS_TOKEN_SCOPE_INSUFFICIENT", .missingPermissions),
            ("unknown", .profile),
        ]
        for (reason, expected) in cases {
            let mock = Transport { request in
                if request.url?.host == "oauth2.googleapis.com" { return (try fixture.token, 200) }
                let body = ["error": [field: [["reason": reason, "message": fixture.address]]]]
                return (try JSONEncoder().encode(body), 403)
            }
            await #expect(throws: expected) {
                try await grant.exchange(code: UUID().uuidString, port: 31889, transport: mock)
            }
            #expect(!expected.message.contains(fixture.address))
        }
    }

    @Test func invalidGrantIdentifiesInitialExchangeOrRenewal() async throws {
        let fixture = Fixture()
        let grant = try GmailAuthorization(configuration: fixture.config)
        let mock = Transport { _ in (Data(#"{"error":"invalid_grant"}"#.utf8), 400) }
        await #expect(throws: GmailError.exchange) {
            try await grant.exchange(code: UUID().uuidString, port: 31889, transport: mock)
        }
        let client = GmailClient(credentials: fixture.credentials, transport: mock)
        await #expect(throws: GmailError.refresh) { try await client.inbox(limit: 1) }
        #expect(await mock.paths == ["/token", "/token"])
    }

    @Test func unauthorizedReadsRefreshOnceAndRejectedSendsNeverRepeat() async throws {
        let fixture = Fixture()
        let mail = OutgoingMail(from: fixture.address, recipients: [fixture.address], raw: Data([255, 252]))
        let cases: [(Int, GmailError)] = [(401, .unauthorized), (403, .inbox), (429, .quota)]
        for (status, readFailure) in cases {
            let sendFailure: GmailError = status == 403 ? .send : readFailure
            let mock = Transport { request in
                if request.url?.host == "oauth2.googleapis.com" { return (try fixture.token, 200) }
                return (Data(), status)
            }
            let client = GmailClient(credentials: fixture.credentials, transport: mock)
            await #expect(throws: readFailure) { try await client.inbox(limit: 1) }
            #expect(await mock.paths.count == (status == 401 ? 4 : 2))
            await #expect(throws: sendFailure) { try await client.submit(mail) }
            #expect(await mock.paths.count { $0.hasSuffix("/messages/send") } == 1)
        }
    }

    @Test func readsInboxWithoutModifyingLabelsAndCachesOnlyUnchangedThreads() async throws {
        let fixture = Fixture()
        let raw = Data("From: Sam <sam@example.com>\r\n\r\nSample".utf8)
        let mock = Transport { request in
            let url = try #require(request.url)
            if url.host == "oauth2.googleapis.com" { return (try fixture.token, 200) }
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + fixture.access)
            let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            switch url.lastPathComponent {
            case "threads":
                #expect(items.contains(URLQueryItem(name: "labelIds", value: "INBOX")))
                #expect(items.contains(URLQueryItem(name: "maxResults", value: "4")))
                return (Data(#"{"threads":[{"id":"ab","historyId":"17"},{"id":"ab","historyId":"17"}]}"#.utf8), 200)
            case "ab":
                let thread = """
                    {"messages":[
                      {"id":"11","labelIds":["SENT"],"sizeEstimate":99999999,
                       "payload":{"headers":[{"name":"Subject","value":"Photos"}]}},
                      {"id":"12","labelIds":["UNREAD","INBOX"],"internalDate":"1700000000000"},
                      {"id":"13","labelIds":["DRAFT"]},
                      {"id":"14","labelIds":["TRASH"]}]}
                    """
                return (Data(thread.utf8), 200)
            case "12":
                #expect(items.contains(URLQueryItem(name: "format", value: "raw")))
                return (try JSONEncoder().encode(["raw": raw.gmailBase64]), 200)
            default: throw ProviderError.malformed
            }
        }
        let client = GmailClient(credentials: fixture.credentials, transport: mock)
        #expect(try await client.inbox(limit: 0).isEmpty)
        for _ in 0..<2 {
            let messages = try await client.inbox(limit: 4)
            try #require(messages.map(\.id) == ["11", "12"])
            #expect(messages[0].threadID == "ab")
            #expect(messages[0].raw.starts(with: Data("Subject: Photos".utf8)))
            #expect(messages[1].raw == raw)
            #expect(messages[1].unread)
            #expect(messages[1].date == Date(timeIntervalSince1970: 1_700_000_000))
        }
        #expect(
            await mock.paths.map { URL(fileURLWithPath: $0).lastPathComponent } == [
                "token", "threads", "ab", "12", "threads",
            ])
    }

    @Test func sendingUsesRFCBytesAndRequiresMatchingAccount() async throws {
        let fixture = Fixture()
        let raw = Data("To: test@example.com\r\nBcc: copy@example.com\r\n\r\nHi".utf8)
        let mock = Transport { request in
            if request.url?.host == "oauth2.googleapis.com" { return (try fixture.token, 200) }
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/gmail/v1/users/me/messages/send")
            let data = try #require(request.httpBody)
            #expect(
                try JSONDecoder().decode([String: String].self, from: data) == [
                    "raw": raw.gmailBase64, "threadId": "af",
                ])
            return (Data(#"{"id":"af2"}"#.utf8), 200)
        }
        let client = GmailClient(credentials: fixture.credentials, transport: mock)
        let recipients = ["test@example.com", "copy@example.com"]
        await #expect(throws: ProviderError.invalidAddress) {
            try await client.submit(OutgoingMail(from: "other@example.com", recipients: recipients, raw: raw))
        }
        #expect(await mock.paths.isEmpty)
        try await client.submit(OutgoingMail(from: fixture.address, recipients: recipients, raw: raw, threadID: "af"))
        #expect(await mock.paths.count == 2)
    }

    @Test func ambiguousSubmissionNeverRetries() async throws {
        let fixture = Fixture()
        let mail = OutgoingMail(from: fixture.address, recipients: ["test@example.com"], raw: Data([255, 252]))
        for status in [0, 200, 503, 302] {
            let mock = Transport { request in
                if request.url?.host == "oauth2.googleapis.com" { return (try fixture.token, 200) }
                if status == 0 { throw ProviderError.offline }
                return (Data(), status)
            }
            let client = GmailClient(credentials: fixture.credentials, transport: mock)
            await #expect(throws: ProviderError.uncertain) { try await client.submit(mail) }
            #expect(await mock.paths.count == 2)
        }
    }
}
