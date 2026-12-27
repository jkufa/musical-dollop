import Foundation
import MailCore

struct RuleOffer: Equatable {
    let target: MailTarget
    var category: String?
    var include: Bool?
    var clearCategory = false
}

struct RuleDraft: Identifiable {
    enum Scope: Hashable {
        case kind(MailKind)
        case subject, exactSubject, sender
    }

    let id: UUID
    let original: MailRule?
    var scope: Scope
    var address: String
    var subjects: [String]
    var include: Bool?
    var category: String?

    init(address: String = "", subject: String = "") {
        id = UUID()
        original = nil
        scope = .subject
        self.address = address
        subjects = [subject]
    }

    init(editing rule: MailRule) {
        id = rule.id
        original = rule
        include = rule.include
        category = rule.category
        switch rule.match {
        case .kind(let kind):
            scope = .kind(kind)
            address = ""
            subjects = [""]
        case .sender(let address):
            scope = .sender
            self.address = address
            subjects = [""]
        case .subject(let phrases, let address):
            scope = .subject
            self.address = address
            subjects = phrases
        case .exactSubject(let subject, let address):
            scope = .exactSubject
            self.address = address
            subjects = [subject]
        }
    }

    var rule: MailRule? {
        guard let match else { return nil }
        return MailRule(id: id, match: match, category: category, include: include)
    }

    private var match: MailRule.Match? {
        switch scope {
        case .kind(let kind): return .kind(kind)
        case .sender: return .sender(address)
        case .subject:
            let phrases = subjects.filter { $0.contains { !$0.isWhitespace } }
            return phrases.isEmpty ? nil : .subject(phrases, from: address)
        case .exactSubject:
            let subject = subjects.first ?? ""
            return subject.contains { !$0.isWhitespace } ? .exactSubject(subject, from: address) : nil
        }
    }

    private var usesAddress: Bool {
        if case .kind = scope { return false }
        return true
    }

    var missing: String? {
        if usesAddress && !MailRule.validAddress(address) { return "Enter the sender’s full address." }
        if match == nil { return "Enter words from the subject, or choose all mail from this sender." }
        if include == nil && category == nil { return "Choose a category, a Focus setting or both." }
        guard rule == nil else { return nil }
        return scope == .exactSubject
            ? "Use a subject with 2 to 200 characters." : "Use subject phrases with 2 to 200 characters."
    }
}

extension MailKind {
    var title: String {
        switch self {
        case .linkedInJobs: "LinkedIn job digests"
        case .linkedInApplications: "LinkedIn application updates"
        case .linkedInMessages: "LinkedIn direct messages"
        }
    }

    var explanation: String {
        switch self {
        case .linkedInJobs:
            "Job recommendations, alerts and digests from LinkedIn."
                + " Leaves out messages, application updates, interviews and recruiters."
        case .linkedInApplications: "Updates from LinkedIn about jobs you applied to."
        case .linkedInMessages: "LinkedIn emails about messages and InMail sent to you."
        }
    }
}

extension MailRule {
    var title: String {
        switch match {
        case .kind(let kind): kind.title
        case .sender(let address): "All mail from " + address
        case .subject(let phrases, _): phrases.map { "“\($0)”" }.formatted(.list(type: .or))
        case .exactSubject(let subject, _): "Exact subject “" + subject + "”"
        }
    }

    var source: String? {
        switch match {
        case .subject(_, let address), .exactSubject(_, let address): address
        case .kind, .sender: nil
        }
    }

    var effect: String {
        [category, include.map { $0 ? "Show in Focus" : "Keep out of Focus" }].compactMap(\.self)
            .joined(separator: " · ")
    }
}
