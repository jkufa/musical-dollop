import Testing

@testable import MailCore

struct MailKindTests {
    private let jobs = "jobs-noreply@linkedin.com"

    @Test(arguments: MailKind.allCases)
    func everyDisplayedExampleIsRecognized(kind: MailKind) {
        for subject in kind.examples {
            #expect(MailKind.recognize(address: jobs, subject: subject) == kind, "\(subject)")
        }
    }

    @Test(arguments: [
        "12 new jobs matching your profile", "17 new jobs matching your profile", "Jobs recommended for you",
        "30+ new jobs in Chicago", "1 new job for product designer", "30+ new jobs in St. Louis",
        "Your weekly job digest", "Your job alert for design lead in New York", "Job recommendations for you",
        "Top job picks for you", "New jobs similar to Product Designer at Pine Studio",
        "New job recommendations based on your profile",
        "product designer: 9 new jobs in Chicago", "12 new jobs for security engineer in Boston",
        "Product Designer at Pine Studio and 8 more jobs in Chicago for you. Apply Now.",
        "14 new product designer jobs in Chicago", "New jobs for “interview coordinator”",
    ])
    func recognizesDigestsAsTheirSubjectsChange(subject: String) {
        #expect(MailKind.recognize(address: jobs, subject: subject) == .linkedInJobs)
        #expect(MailKind.recognize(address: jobs.uppercased(), subject: subject.uppercased()) == .linkedInJobs)
    }

    @Test(arguments: [
        "Your job alert has been disabled", "Confirm your job alert for software engineer",
        "Activate your job alert for software engineer", "Action needed on your job alert",
        "Time to renew your job alerts", "Changes to your Job Alert subscription", "RE : 30+ new jobs in Chicago",
        "Re: 12 new jobs matching your profile", "Mira from HR is asking about new jobs",
        "Mira from HR: 2 new jobs for you", "Your account has been locked. 20 new jobs",
        "20 new jobs. Your account has been locked", "Payment failed for job alerts",
        "Your job alert for Product Designer needs your attention", "Job alert: Update your payment method",
        "Job alert: Review a change to your preferences", "Jobs for you — please reply to schedule a call",
        "Jobs for you: “Please schedule a call”", "New jobs for “Your account has been locked”",
        "17 new jobs for \"Please reply to hiring manager\"", "Jobs for you: a note from Pine Studio",
        "Jobs for you — important update", "Jobs matching your profile — warning",
        "12 new jobs near you — final notice", "Job alert for work — immediate response required",
        "New jobs matching your profile from HR", "Jobs for you — approval requested",
        "Your job alert for designer has expired", "New jobs for you: interview invitation from Pine Studio",
        "Interview invitation from Pine Studio", "A recruiter has new jobs for you", "Urgent: 12 new jobs for you",
        "Mira started a new job", "2 jobs need your attention", "Your update from Pine Studio", "Security alert", "",
    ])
    func ambiguousAndUrgentSubjectsStayUnrecognized(subject: String) {
        for sender in [jobs, "jobalerts-noreply@linkedin.com", "jobs-listings@linkedin.com"] {
            #expect(MailKind.recognize(address: sender, subject: subject) == nil)
        }
    }

    @Test func messagesAndApplicationsStaySeparateFromDigestsAtTheSameAddress() {
        let expected: [(String, MailKind?)] = [
            ("Mira sent you a message", .linkedInMessages), ("You have 3 new messages", .linkedInMessages),
            ("Your application was viewed by Pine Studio", .linkedInApplications),
            ("Your application to Pine Studio", .linkedInApplications),
            ("Your application: interview request", nil),
        ]
        for (subject, kind) in expected {
            #expect(MailKind.recognize(address: jobs, subject: subject) == kind, "\(subject)")
        }
        for sender in ["inmail-hit-reply@linkedin.com", "messages-noreply@linkedin.com", "hit-reply@linkedin.com"] {
            #expect(MailKind.recognize(address: sender, subject: "12 new jobs for you") == .linkedInMessages)
        }
        #expect(MailKind.recognize(address: "mira@linkedin.com", subject: "12 new jobs for you") == nil)
    }

    @Test(arguments: [
        "jobs-noreply@linkedin.com.example.org", "jobs-noreply@notlinkedin.com", "jobs-noreply@linkedln.com",
        "jobs@example.org", "linkedin.com", "jobs-noreply@linkedin.com@example.org", "",
    ])
    func unrelatedAndLookalikeSendersNeverMatchOnSubjectAlone(address: String) {
        for kind in MailKind.allCases {
            for subject in kind.examples { #expect(MailKind.recognize(address: address, subject: subject) == nil) }
        }
    }

    @Test func alertsThatLeadWithASavedSearchComeOnlyFromTheAlertSender() {
        let subject = "“product designer”: Pine Studio - Senior Product Designer and more"
        #expect(MailKind.recognize(address: "jobalerts-noreply@linkedin.com", subject: subject) == .linkedInJobs)
        #expect(MailKind.recognize(address: jobs, subject: subject) == nil)
        for subject in [
            "“Product Designer”: Pine Studio would like to schedule a call",
            "“Product Designer”: You have a new connection",
            "“Product Designer”: Pine Studio - Apply by tomorrow",
        ] {
            #expect(MailKind.recognize(address: "jobalerts-noreply@linkedin.com", subject: subject) == nil)
        }
    }

    @Test func longSubjectsAreSkippedQuickly() {
        let subject = "12 new jobs for " + String(repeating: "a. b", count: 10_000)
        var kind: MailKind? = .linkedInJobs
        let elapsed = ContinuousClock().measure { kind = MailKind.recognize(address: jobs, subject: subject) }
        #expect(kind == nil && elapsed < .seconds(1))
    }
}
