import Foundation

public enum MailKind: String, Codable, CaseIterable, Sendable {
    case linkedInJobs, linkedInApplications, linkedInMessages

    public var examples: [String] {
        switch self {
        case .linkedInJobs:
            [
                "12 new jobs matching your profile", "Your job alert for product designer",
                "Jobs you may be interested in",
            ]
        case .linkedInApplications:
            ["Your application was viewed by Pine Studio", "Your application to Pine Studio"]
        case .linkedInMessages:
            ["Mira sent you a message", "You have 2 new messages"]
        }
    }

    public static func recognize(address: String, subject: String) -> MailKind? {
        let parts = address.lowercased().split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1] == "linkedin.com" || parts[1].hasSuffix(".linkedin.com")
        else { return nil }
        let sender = parts[0]
        let text = SubjectText.folded(subject)
        guard !text.isEmpty, text.count <= 300 else { return nil }
        if sender.contains("messag") || sender.contains("inmail") || sender.contains("hit-reply")
            || message.matches(text)
        {
            return .linkedInMessages
        }
        guard !reply.matches(text) else { return nil }
        let unquoted = quotes.removingMatches(in: text)
        if application.matches(unquoted) { return attention.matches(unquoted) ? nil : .linkedInApplications }
        guard jobSenders.contains(sender) else { return nil }
        let untitled = jobTitle.removingMatches(in: text)
        guard !attention.matches(untitled), !status.matches(untitled),
            !SubjectText.mayNeedAttention(inFolded: untitled)
        else { return nil }
        let alert = sender.hasPrefix("jobalert") && searchListing.matches(text)
        return alert || listsJobs(text) ? .linkedInJobs : nil
    }

    func isRoutine(subject: String, from address: String) -> Bool {
        guard self != .linkedInJobs else { return true }
        guard let sender = address.lowercased().split(separator: "@").first else { return false }
        let text = SubjectText.folded(subject)
        let includingQuotes = Self.jobTitle.removingMatches(in: text)
        guard !Self.attention.matches(includingQuotes), !SubjectText.mayNeedAttention(inFolded: includingQuotes)
        else { return false }
        if self == .linkedInApplications {
            return Self.jobSenders.contains(sender) && Self.applicationNotice.matches(text)
        }
        return (Self.messageSenders.contains(sender) || Self.jobSenders.contains(sender))
            && Self.messageNotice.matches(text)
    }

    private static func listsJobs(_ subject: String) -> Bool {
        let text = invitation.removingMatches(in: subject)
        guard singleSentence.matches(text) else { return false }
        let counted = prefix.removingMatches(in: text)
        guard !personal.matches(String(text.dropLast(counted.count))) else { return false }
        return count.matches(counted) || digest.matches(text) || recommendations.contains { $0.matches(text) }
    }

    private static let jobSenders: Set<Substring> = [
        "jobs-noreply", "jobalerts-noreply", "jobs-listings", "job-alerts-noreply", "jobrecommendations-noreply",
        "jobs-listings-noreply", "applications-noreply", "notifications-noreply",
    ]
    private static let messageSenders: Set<Substring> = [
        "messages-noreply", "messaging-noreply", "inmail-noreply", "inmail-hit-reply", "hit-reply",
    ]
    private static let applicationNotice = SubjectPattern(
        #"^your (job )?application (was |has been )?(viewed|submitted|sent|received)"#
            + #"( (by|to) \w[\w&'+-]*( \w[\w&'+-]*){0,3})?[.!]?$"#)
    private static let messageNotice = SubjectPattern(
        #"^((\w[\w'-]* ){1,5}(sent you (a|an|\d+)( new)? (message|inmail)s?|messaged you)"#
            + #"|(you have )?(a|an|\d+) (new|unread) (message|inmail)s?)[.!]?$"#)
    private static let message = SubjectPattern(
        #"\b(messaged you|replied to you|(message|inmail) from|sent you (a|an|\d+)( new)? (message|inmail)s?"#
            + #"|(new|unread) (message|inmail)s?)\b"#)
    private static let reply = SubjectPattern(#"^(re|fwd?|aw)\b[^a-z]{0,6}:"#)
    private static let quotes = SubjectPattern(#""[^"]*""#)
    private static let application = SubjectPattern(
        #"\b(your( \w+){0,3} application|applied (to|for)"#
            + #"|application (to|for|was|is|has|sent|submitted|received|viewed|update|status))\b"#)
    private static let attention = SubjectPattern(
        #"\b(interview\w*|recruit(er|ers|ing)|hiring (manager|team)|offer(s|ed)?|invit\w+"#
            + #"|reached out|wants to|urgent|action|deadline|assessment"#
            + #"|security|verif\w*|passwords?|sign[ -]?in|log[ -]?in"#
            + #"|attention|please|respond|reply|replies|schedule|reschedule|would like|call|contacted|contact you"#
            + #"|billing|payment|invoice|receipt|subscription|refund|account (access|settings|update))\b"#)
    private static let status = SubjectPattern(
        #"\b(has|have|had|is|are|was|were|will|failed|locked|asking|needed|changed|ended"#
            + #"|created|disabled|deactivated|removed|deleted|paused|stopped|turned off"#
            + #"|cancel\w*|expir\w*|renew\w*|confirm\w*|activat\w*|messages?|applications?)\b"#)
    private static let jobTitle = SubjectPattern(
        #"\b(security|recruiting|interview|application|applications|offer) "#
            + #"(engineer|manager|analyst|architect|coordinator|specialist|developer|lead"#
            + #"|consultant|designer|director)s?\b"#
    )
    private static let searchListing = SubjectPattern(#"^"[^"]+": \S.+ [-–—] \S.+ and (\d+\+? )?more( jobs)?[.!]?$"#)
    private static let invitation = SubjectPattern(#"[.!]? apply (now|today)[.!]?$"#)
    private static let singleSentence = SubjectPattern(#"^(\b\w{1,3}\.|[^.!?;])*[.!]?$"#)
    private static let prefix = SubjectPattern(#"^[^:]{1,80}: (?=\d)"#)
    private static let personal = SubjectPattern(#"\b(from|your|you|my|we|hr|account|payment|billing)\b"#)
    private static let count = SubjectPattern(
        #"^\d+\+? (new ([^\s:]+ ){0,4}jobs?[.!]?|(new )?([^\s:]+ ){0,4}jobs? "#
            + #"(for|in|near|matching|that match|similar to|based on) .+)$"#)
    private static let digest = SubjectPattern(
        #"^((your|the|new|top|latest|daily|weekly|recommended) )*job "#
            + #"(digest|recommendations?|matches|picks|alerts?)[.!]?(( for| in| based on) .+)?$"#)
    private static let recommendations = [
        SubjectPattern(
            #"^((new|more|similar|top|latest|recommended) )+jobs"#
                + #"( (for|in|near|matching|that match|similar to|based on) .+)?[.!]?$"#),
        SubjectPattern(
            #"^jobs (recommended )?((for|matching|that match|similar to|near|based on) [^:;!?]+"#
                + #"|you may be interested in|you (may|might) like)[.!]?$"#),
        SubjectPattern(#"^[^:]+ at [^:]+ and \d+\+? more (new )?jobs( (for|in|near) .+)?[.!]?$"#),
    ]
}

struct SubjectPattern: Sendable {
    private let expression: NSRegularExpression

    init(_ pattern: String) {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            preconditionFailure("Invalid built-in notification pattern")
        }
        self.expression = expression
    }

    func matches(_ subject: String) -> Bool {
        expression.firstMatch(in: subject, range: NSRange(subject.startIndex..., in: subject)) != nil
    }

    func removingMatches(in subject: String) -> String {
        expression.stringByReplacingMatches(
            in: subject, range: NSRange(subject.startIndex..., in: subject), withTemplate: "")
    }
}
