import Foundation

extension WireMail {
    public static func outgoing(
        _ draft: Draft, from: String, replyingTo thread: MailThread?, provider: MailProvider
    ) throws -> OutgoingMail {
        guard draft.space == provider.space, draft.threadID == thread?.id, draft.ready,
            draft.body.utf8.count <= 2_000_000, draft.subject.utf8.count <= 4096,
            safeHeader(draft.subject)
        else { throw ProviderError.malformed }
        guard WireAddress.valid(from) else { throw ProviderError.invalidAddress }
        var seen: Set<String> = []
        func addresses(_ field: String) throws -> [String] {
            guard safeHeader(field), field.utf8.count <= 16_384 else { throw ProviderError.invalidAddress }
            if field.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
            return try WireAddress.split(field).compactMap { token in
                guard let item = WireAddress(token) else { throw ProviderError.invalidAddress }
                return seen.insert(item.address.lowercased()).inserted ? item.address : nil
            }
        }
        let primary = try addresses(draft.recipient)
        let copies = try addresses(draft.copies)
        let blind = try addresses(draft.blindCopies)
        let recipients = primary + copies + blind
        guard !primary.isEmpty, recipients.count <= 100 else { throw ProviderError.invalidAddress }
        let domain = from.split(separator: "@").last.map(String.init) ?? "localhost"
        var headers = [
            "Date: " + WireDate.header(.now), "Message-ID: <\(draft.id.uuidString)@\(domain)>",
            "From: " + from, "To: " + primary.joined(separator: ",\r\n "),
        ]
        if !copies.isEmpty { headers.append("Cc: " + copies.joined(separator: ",\r\n ")) }
        if provider == .gmail && !blind.isEmpty { headers.append("Bcc: " + blind.joined(separator: ",\r\n ")) }
        headers.append("Subject: " + subject(draft.subject))
        let parent = draft.replyContext ?? thread.map { Draft.ReplyContext($0.latest) }
        if let parent { headers += try replyHeaders(parent) }
        headers.append("MIME-Version: 1.0")
        let message = (headers + (try mimeBody(draft))).joined(separator: "\r\n") + "\r\n"
        guard message.utf8.count <= 12_000_000 else { throw ProviderError.malformed }
        return OutgoingMail(
            from: from, recipients: recipients, raw: Data(message.utf8),
            threadID: provider == .gmail ? parent?.providerThreadID : nil)
    }

    private static func safeHeader(_ value: String) -> Bool {
        value.rangeOfCharacter(from: WireHeaders.unsafeCharacters) == nil
    }

    private static func replyHeaders(_ parent: Draft.ReplyContext) throws -> [String] {
        guard let id = parent.internetMessageID else { return [] }
        let references = parent.referenceIDs + [id]
        guard references.allSatisfy({ WireHeaders.messageIDs($0) == [$0] }) else {
            throw ProviderError.malformed
        }
        return ["In-Reply-To: " + id, "References: " + references.joined(separator: "\r\n ")]
    }

    private static func subject(_ text: String) -> String {
        if text.utf8.count <= 68 && text.utf8.allSatisfy({ $0 < 127 }) && !text.contains("=?") { return text }
        var lines: [String] = []
        var bytes = Data()
        func encoded(_ data: Data) -> String { "=?UTF-8?B?" + data.base64EncodedString() + "?=" }
        for scalar in text.unicodeScalars {
            if bytes.count + scalar.utf8.count > 42 {
                lines.append(encoded(bytes))
                bytes.removeAll(keepingCapacity: true)
            }
            bytes.append(contentsOf: scalar.utf8)
        }
        if !bytes.isEmpty { lines.append(encoded(bytes)) }
        return lines.joined(separator: "\r\n ")
    }

    private static func mimeBody(_ draft: Draft) throws -> [String] {
        let body = draft.body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let text = [
            "Content-Type: text/plain; charset=UTF-8", "Content-Transfer-Encoding: base64", "",
            Data(body.utf8).base64EncodedString(options: .lineLength76Characters),
        ]
        guard let attachments = draft.attachments, !attachments.isEmpty else { return text }
        guard attachments.count <= 100, attachments.reduce(0, { $0 + $1.data.count }) <= 5_000_000
        else { throw ProviderError.malformed }
        let boundary = "Delight-" + draft.id.uuidString
        var parts = ["Content-Type: multipart/mixed; boundary=\"\(boundary)\"", "", "--" + boundary] + text
        for attachment in attachments {
            guard !attachment.name.isEmpty, safeHeader(attachment.name), attachment.name.utf8.count <= 255,
                let filename = attachment.name.addingPercentEncoding(
                    withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._")))
            else { throw ProviderError.malformed }
            parts += [
                "--" + boundary, "Content-Type: application/octet-stream", "Content-Transfer-Encoding: base64",
                "Content-Disposition: attachment; filename*=UTF-8''" + filename, "",
                attachment.data.base64EncodedString(options: .lineLength76Characters),
            ]
        }
        return parts + ["--" + boundary + "--"]
    }
}
