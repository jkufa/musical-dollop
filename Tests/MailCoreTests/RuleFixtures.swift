import Foundation
import Testing

@testable import MailCore

struct RuleFixtures {
    static let jobs = "jobs-noreply@linkedin.com"
    static let shop = "updates@shop.example"

    static func email(
        _ id: String, _ subject: String, from address: String = jobs, thread: String? = nil, time: TimeInterval? = nil,
        sent: Bool? = false, inInbox: Bool = true
    ) -> RemoteMessage {
        let raw = "From: Sender <\(address)>\nTo: me@example.org\nSubject: \(subject)\n\nSynthetic text"
        return RemoteMessage(
            id: id, threadID: thread ?? id, raw: Data(raw.utf8), unread: true,
            date: time.map(Date.init(timeIntervalSince1970:)), sent: sent, inInbox: inInbox)
    }

    static func account(_ messages: [RemoteMessage], space: MailSpace = .work) -> AccountMail {
        AccountMail(space: space, threads: WireMail.threads(messages, account: "me@example.org"), samplesAllowed: false)
    }

    static func digests(category: String? = "Jobs", include: Bool? = false) throws -> MailRule {
        try #require(MailRule(match: .kind(.linkedInJobs), category: category, include: include))
    }

    static func subject(
        _ phrases: [String], from address: String = shop, category: String? = nil, include: Bool? = nil,
        updated: Date = .now
    ) throws -> MailRule {
        try #require(
            MailRule(match: .subject(phrases, from: address), category: category, include: include, updated: updated))
    }

    static func sender(
        _ address: String = shop, category: String? = nil, include: Bool? = nil, updated: Date = .now
    ) throws -> MailRule {
        try #require(MailRule(match: .sender(address), category: category, include: include, updated: updated))
    }
}

extension AccountMail {
    func target(_ id: String) throws -> MailTarget {
        let thread = try #require(cachedThreads.first { $0.messages.contains { $0.remoteID == id } })
        let message = try #require(thread.messages.first { $0.remoteID == id })
        return MailTarget(thread: thread.id, message: message.id)
    }

    func shows(_ id: String) throws -> Bool {
        let target = try target(id)
        return isInFocus(thread: target.thread, message: target.message)
    }

    func category(_ id: String) throws -> String? { category(for: try target(id).thread) }
}
