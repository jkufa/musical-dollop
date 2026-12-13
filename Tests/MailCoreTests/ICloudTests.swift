import Foundation
import MailCurl
import Testing

@testable import MailCore

private actor InboxScript: ICloudChannel {
    private var stream: Data
    private let chunk: Int
    private(set) var requests: [String] = []

    init(_ responses: [String], chunk: Int = 256) {
        stream = Data((responses.joined(separator: "\r\n") + "\r\n").utf8)
        self.chunk = chunk
    }

    func send(_ data: Data) throws {
        guard let line = String(data: data, encoding: .utf8) else { throw ProviderError.malformed }
        guard line.hasSuffix("\r\n"), !line.dropLast().contains(where: \.isNewline) else {
            throw ProviderError.malformed
        }
        if line.contains(" LOGIN ") {
            requests.append(line.contains("@") ? "full address" : "local part")
        } else {
            requests.append(String(line.dropLast()))
        }
    }

    func receive() throws -> Data {
        guard !stream.isEmpty else { throw ProviderError.offline }
        let bytes = Data(stream.prefix(chunk))
        stream.removeFirst(bytes.count)
        return bytes
    }
}

struct ICloudTests {
    private let address = "sample@example.com"
    private let open = [
        "* OK ready", "A1 OK accepted", "* 220 EXISTS", "* OK [UIDVALIDITY 482] current", "A2 OK [READ-ONLY] ready",
    ]

    private func messages(_ script: InboxScript, limit: Int = 2) async throws -> [RemoteMessage] {
        var session = ICloudSession(channel: script)
        return try await session.inbox(address: address, password: UUID().uuidString, limit: limit)
    }

    @Test(arguments: [1, 3, 4096])
    func fetchesRecentMessagesWithoutMarkingRead(chunk: Int) async throws {
        let first = "Subject: café\r\n\r\nRésumé\r\nA4 OK done\r\n* BYE"
        let second = "Subject: hello\r\n\r\nHi!"
        let script = InboxScript(
            open + [
                "* 219 FETCH (FLAGS (\\Seen \\Flagged) UID 880 RFC822.SIZE \(first.utf8.count))",
                "* 220 FETCH (UID 881 RFC822.SIZE \(second.utf8.count) FLAGS ())",
                "A3 OK fetched",
                "* 219 FETCH (BODY[] {\(first.utf8.count)}\r\n\(first) UID 880)",
                "* 220 FETCH (UID 881 BODY[] {\(second.utf8.count)}\r\n\(second))",
                "A4 ok complete",
            ], chunk: chunk)
        let fetched = try await messages(script)
        #expect(fetched.map(\.id) == ["482:881", "482:880"])
        #expect(fetched.map(\.unread) == [true, false])
        #expect(fetched.map(\.raw) == [Data(second.utf8), Data(first.utf8)])
        let requests = await script.requests
        #expect(
            requests == [
                "local part", "A2 EXAMINE INBOX", "A3 FETCH 219:220 (UID FLAGS RFC822.SIZE)",
                "A4 UID FETCH 881,880 (UID BODY.PEEK[])",
            ])
    }

    @Test func unchangedUIDsReuseBodiesButRefreshFlags() async throws {
        let script = InboxScript(
            open + [
                "* 219 FETCH (UID 5 FLAGS () RFC822.SIZE 3)",
                "* 220 FETCH (UID 6 FLAGS (\\Seen) RFC822.SIZE 3)", "A3 OK fetched",
                "* 220 FETCH (UID 6 BODY[] {3}\r\nnew)", "A4 OK done",
            ])
        var session = ICloudSession(channel: script, cachedBodies: ["482:5": Data("old".utf8), "481:6": Data()])
        let result = try await session.inbox(address: address, password: UUID().uuidString, limit: 2)
        #expect(result.map(\.raw) == [Data("new".utf8), Data("old".utf8)])
        #expect(result.map(\.unread) == [false, true])
        #expect(await script.requests.last == "A4 UID FETCH 6 (UID BODY.PEEK[])")
        #expect(session.fetchedBodies.count == 2)
    }

    @Test func emptyInboxAndFullAddressFallback() async throws {
        let script = InboxScript([
            "* OK ready", "A1 NO denied", "A2 OK accepted", "* OK [UIDVALIDITY 92] current", "* 0 EXISTS",
            "A3 OK ready",
        ])
        #expect(try await messages(script).isEmpty)
        let requests = await script.requests
        #expect(requests == ["local part", "full address", "A3 EXAMINE INBOX"])
    }

    @Test func rejectsUnsafeInputAndMalformedReplies() async {
        let denied = InboxScript(["* OK ready", "A1 NO denied", "A2 NO denied"])
        await #expect(throws: ProviderError.authentication) { try await messages(denied) }
        let broken = InboxScript(["* OK ready", "A1 OK accepted", "* 1 EXISTS", "A2 OK ready"])
        await #expect(throws: ProviderError.malformed) { try await messages(broken) }
        let script = InboxScript(["* OK ready"])
        var session = ICloudSession(channel: script)
        await #expect(throws: ProviderError.authentication) {
            try await session.inbox(address: address, password: UUID().uuidString + "\r\n", limit: 10)
        }
        #expect(await script.requests.isEmpty)
    }

    @Test func largeBodiesRequestOnlyMetadata() async throws {
        let headers = "From: sender@example.com\r\nSubject: Big\r\n\r\n"
        let script = InboxScript(
            open + [
                "* 220 FETCH (UID 500 FLAGS () RFC822.SIZE 5000000)", "A3 OK fetched",
                "* 220 FETCH (UID 500 BODY[HEADER.FIELDS (FROM SUBJECT)]<0> {\(headers.utf8.count)}\r\n\(headers))",
                "A4 OK fetched",
            ])
        let fetched = try await messages(script, limit: 1)
        let message = try #require(fetched.first)
        #expect(message.id == "482:500")
        #expect(String(data: message.raw, encoding: .utf8)?.hasPrefix(headers) == true)
        let request = try #require(await script.requests.last)
        #expect(request.hasPrefix("A4 UID FETCH 500 (UID BODY.PEEK[HEADER.FIELDS"))
        #expect(request.hasSuffix("]<0.65536>)"))
    }

    @Test func snapshotBudgetPrioritizesNewestBodies() async throws {
        let metadata = (1...7).map { "* \(213 + $0) FETCH (UID \($0) FLAGS () RFC822.SIZE 2000000)" }
        let bodies = (2...7).map { "* \(213 + $0) FETCH (UID \($0) BODY[] {2}\r\nHi)" }
        let script = InboxScript(
            open + metadata + ["A3 OK fetched"] + bodies + [
                "A4 OK fetched", "* 214 FETCH (UID 1 BODY[HEADER.FIELDS (FROM)]<0> {2}\r\n\r\n)",
                "A5 OK fetched",
            ])
        let fetched = try await messages(script, limit: 7)
        #expect(fetched.count == 7)
        let requests = await script.requests
        #expect(requests.contains("A4 UID FETCH 7,6,5,4,3,2 (UID BODY.PEEK[])"))
        #expect(requests.last?.hasPrefix("A5 UID FETCH 1 (UID BODY.PEEK[HEADER.FIELDS") == true)
    }

    @Test func incompleteSnapshotsCannotReplaceACachedInbox() async {
        let missingUID = InboxScript(open + ["* 220 FETCH (FLAGS () RFC822.SIZE 22)", "A3 OK fetched"])
        await #expect(throws: ProviderError.malformed) { try await messages(missingUID, limit: 1) }
        let missingBody = InboxScript(
            open + ["* 220 FETCH (UID 5 FLAGS () RFC822.SIZE 22)", "A3 OK fetched", "A4 OK fetched"])
        await #expect(throws: ProviderError.malformed) { try await messages(missingBody, limit: 1) }
    }

    @Test func invalidAccountFailsBeforeConnection() async throws {
        let empty = ICloudClient(address: "sample@icloud.com", password: "")
        await #expect(throws: ProviderError.authentication) { try await empty.inbox(limit: 1) }
        let unsupported = ICloudClient(address: address, password: UUID().uuidString)
        await #expect(throws: ProviderError.invalidAddress) { try await unsupported.inbox(limit: 1) }
        let valid = ICloudClient(address: "sample@icloud.com", password: UUID().uuidString)
        #expect(try await valid.inbox(limit: 0).isEmpty)
    }

    @Test func rejectsOversizedOrTruncatedLiterals() async {
        let metadata = open + ["* 220 FETCH (UID 5 FLAGS () RFC822.SIZE 22)", "A3 OK fetched"]
        let giant = InboxScript(metadata + ["* 220 FETCH (UID 5 BODY[] {2000001}"])
        await #expect(throws: ProviderError.malformed) { try await messages(giant, limit: 1) }
        let incomplete = InboxScript(metadata + ["* 220 FETCH (UID 5 BODY[] {22}", "abc"])
        await #expect(throws: ProviderError.offline) { try await messages(incomplete, limit: 1) }
    }

    @Test func smtpAcceptsOnlyTheIntendedEnvelopeAndKeepsBlindRecipientsPrivate() throws {
        func validate(sender: String, recipient: String, headers: String = "Subject: hello") throws {
            let raw = Data(("From: " + sender + "\r\n" + headers + "\r\n\r\nHello\r\n").utf8)
            let mail = OutgoingMail(from: sender, recipients: [recipient], raw: raw)
            try ICloudClient.validate(mail, address: address)
        }
        let recipient = "reader@example.com"
        try validate(sender: address, recipient: recipient)
        #expect(throws: ProviderError.invalidAddress) { try validate(sender: recipient, recipient: recipient) }
        #expect(throws: ProviderError.invalidAddress) {
            try validate(sender: address, recipient: recipient + "\r\nRCPT TO:<bad@example.com>")
        }
        #expect(throws: ProviderError.malformed) {
            try validate(sender: address, recipient: recipient, headers: "Subject: hello\r\nBcc: hidden@example.com")
        }
    }

    @Test func customSenderMustMatchBothConfigurationAndFromHeader() throws {
        let login = "reader@icloud.com"
        let alias = "reader@example.org"
        var draft = Draft(space: .personal)
        draft.body = "Hello"
        draft.recipient = "other@example.net"
        let mail = try WireMail.outgoing(draft, from: alias, replyingTo: nil, provider: .iCloud)
        try ICloudClient.validate(mail, address: login, alias: alias)
        #expect(throws: ProviderError.invalidAddress) { try ICloudClient.validate(mail, address: login) }
        let mismatched = OutgoingMail(from: login, recipients: mail.recipients, raw: mail.raw)
        #expect(throws: ProviderError.malformed) {
            try ICloudClient.validate(mismatched, address: login, alias: alias)
        }
    }

    @Test func submissionKeepsLostConfirmationSeparateFromRefusal() throws {
        func check(_ code: Int, completed: Bool = false, denied: Bool = false, bytes: Int = 0) throws {
            try ICloudClient.checkSubmission(MailClassifySubmission(code, completed, denied, bytes))
        }
        try check(250, completed: true, bytes: 100)
        #expect(throws: ProviderError.authentication) { try check(535) }
        #expect(throws: ProviderError.authentication) { try check(0, denied: true) }
        #expect(throws: ProviderError.refused) { try check(550) }
        #expect(throws: ProviderError.refused) { try check(452, bytes: 100) }
        #expect(throws: ProviderError.offline) { try check(0) }
        #expect(throws: ProviderError.uncertain) { try check(0, bytes: 100) }
        #expect(throws: ProviderError.uncertain) { try check(354, bytes: 100) }
        #expect(throws: ProviderError.uncertain) { try check(250, bytes: 100) }
    }
}
