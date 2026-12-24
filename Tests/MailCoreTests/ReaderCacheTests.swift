import Foundation
import Testing

@testable import MailCore

struct ReaderCacheTests {
    private struct Source: MailProviderClient {
        let message: RemoteMessage

        func inbox(limit _: Int) -> [RemoteMessage] { [message] }
        func submit(_: OutgoingMail) throws { throw ProviderError.offline }
    }

    @Test func firstRefreshReplacesSimplifiedMailAndKeepsOlderReferencedThreads() async throws {
        let identity = MailIdentity(provider: .gmail, address: "reader@example.org")
        let raw = """
            From: Studio <studio@example.org>
            Subject: Invitation
            Content-Type: multipart/alternative; boundary=choices

            --choices
            Content-Type: text/plain

            Plain copy
            --choices
            Content-Type: text/html

            <p><a href="https://example.org/event">View invitation</a></p>
            --choices
            Content-Type: text/calendar

            BEGIN:VCALENDAR
            END:VCALENDAR
            --choices--
            """
        let message = RemoteMessage(id: "event", threadID: "party", raw: Data(raw.utf8), unread: true)
        let thread = try #require(WireMail.threads([message], account: identity.address).first)
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        func store() -> ConnectedStore {
            ConnectedStore(identity: identity, client: Source(message: message), folder: folder)
        }
        func legacyThread(id: Int, title: String) -> [String: Any] {
            let old: [String: Any] = [
                "id": id, "sender": "Studio", "address": "studio@example.org", "timestamp": "",
                "copies": [String](), "body": ["plain": ["_0": "Plain copy"]],
            ]
            return [
                "id": id, "subject": title, "preview": "Plain copy", "unread": true,
                "latest": old, "messages": [old],
            ]
        }
        let snapshot: [String: Any] = [
            "identity": ["provider": identity.provider.rawValue, "address": identity.address],
            "threads": [legacyThread(id: thread.id, title: "Invitation"), legacyThread(id: -1, title: "Older")],
        ]
        try JSONSerialization.data(withJSONObject: snapshot).write(to: folder.appending(path: "inbox.json"))
        let account = store()
        let old = try await account.cached()
        #expect(old.first?.latest.body == .plain("Plain copy"))
        _ = try await account.refresh(keeping: [-1])
        let reopened = try await store().cached()
        try #require(reopened.count == 2)
        #expect(reopened.first == thread)
        #expect(reopened.first?.preview == "View invitation")
        #expect(reopened.last == old.last)
        guard case .html(let markup) = thread.latest.body else {
            Issue.record("Expected the supported HTML alternative")
            return
        }
        #expect(markup.contains("https://example.org/event"))
    }
}
