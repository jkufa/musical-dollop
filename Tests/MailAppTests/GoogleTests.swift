import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct GoogleTests {
    @Test func syntheticRedirectReachesAnEphemeralLoopbackPort() async throws {
        let client = [
            "client_id": UUID().uuidString + ".apps.googleusercontent.com", "client_secret": UUID().uuidString,
        ]
        let grant = try GmailAuthorization(configuration: JSONEncoder().encode(["installed": client]))
        let code = UUID().uuidString
        var response: Task<Int?, any Error>?
        let listener = try GoogleCallback(grant: grant) { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            guard let redirect = items?.first(where: { $0.name == "redirect_uri" })?.value,
                var local = URLComponents(string: redirect), local.host == "127.0.0.1", local.scheme == "http"
            else { return false }
            local.queryItems = [
                URLQueryItem(name: "code", value: code), URLQueryItem(name: "state", value: grant.state),
            ]
            guard let target = local.url else { return false }
            response = Task {
                let session = URLSession(configuration: .ephemeral)
                defer { session.invalidateAndCancel() }
                let (_, result) = try await session.data(from: target)
                return (result as? HTTPURLResponse)?.statusCode
            }
            return true
        }
        let authorization = Task { try await listener.authorize() }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            authorization.cancel()
        }
        defer { timeout.cancel() }
        let (received, port) = try await authorization.value
        #expect(try await response?.value == 200)
        #expect(received == code)
        #expect(port > 0)
    }

    @Test func callbackRequiresTheExpectedHostPathAndUniqueState() throws {
        let state = UUID().uuidString
        let code = UUID().uuidString
        let query = "state=\(state)&code=\(code)"
        let host = "127.0.0.1:31999"
        func parse(_ path: String, authority: String = "127.0.0.1:31999") -> Result<String, GmailError>? {
            GoogleCallback.parse("GET \(path) HTTP/1.1\r\nHost: \(authority)", port: 31999, state: state)
        }
        #expect(parse("/?\(query)") == .success(code))
        #expect(parse("/?state=\(state)&error=access_denied") == .failure(.denied))
        #expect(parse("/?state=\(state)&error=admin_policy_enforced") == .failure(.workspacePolicy))
        #expect(parse("/?\(query)&error=access_denied") == nil)
        #expect(parse("/?\(query)", authority: "example.com") == nil)
        #expect(parse("/?\(query)", authority: host + "\r\nHost: " + host) == nil)
        #expect(parse("/?state=x&code=\(code)") == nil)
        #expect(parse("/?\(query)&state=\(state)") == nil)
        #expect(parse("/?\(query)&code=\(code)") == nil)
        #expect(parse("/callback?\(query)") == nil)
    }
}
