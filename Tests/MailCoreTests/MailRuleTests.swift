import Foundation
import Testing

@testable import MailCore

struct MailRuleTests {
    private typealias Make = RuleFixtures
    private let early = Date(timeIntervalSince1970: 1)
    private let late = Date(timeIntervalSince1970: 2)

    @Test func eachFieldTakesTheMostSpecificRuleAndTiesTakeTheNewest() throws {
        let rules = try [
            Make.sender(category: "Shopping", include: false, updated: late),
            Make.subject(["order update"], category: "Travel", updated: early),
            Make.subject(["urgent order update"], include: true, updated: early),
            Make.subject(["order"], category: "Reading", include: false, updated: late),
        ]
        for ordered in [rules, rules.reversed()] {
            let set = MailRuleSet(ordered)
            let urgent = FocusEffects(set.matches(address: Make.shop, subject: "Urgent order update"))
            #expect(urgent.category?.category == "Travel" && urgent.focus?.include == true)
            let plain = FocusEffects(set.matches(address: Make.shop.uppercased(), subject: "Your order"))
            #expect(plain.category?.category == "Reading" && plain.focus?.include == false)
            let other = FocusEffects(set.matches(address: Make.shop, subject: "Hello"))
            #expect(other.category?.category == "Shopping" && other.focus?.include == false)
            #expect(set.matches(address: "other@shop.example", subject: "Urgent order update").isEmpty)
        }
        let older = try Make.sender(include: false, updated: early)
        let newer = try Make.sender(include: true, updated: late)
        for pair in [[older, newer], [newer, older]] {
            #expect(MailRuleSet(pair).matches(address: Make.shop, subject: "").first == newer)
        }
    }

    @Test func aSubjectRuleIsNarrowerThanAKindAndAKindIsNarrowerThanItsSender() throws {
        let rules = try [
            Make.sender(Make.jobs, include: true, updated: late), Make.digests(),
            Make.subject(["staff designer"], from: Make.jobs, include: true, updated: early),
        ]
        let set = MailRuleSet(rules)
        #expect(set.matches(address: Make.jobs, subject: "3 new jobs for staff designer").first == rules[2])
        #expect(set.matches(address: Make.jobs, subject: "3 new jobs for you").first == rules[1])
        #expect(set.matches(address: Make.jobs, subject: "Interview tomorrow") == [rules[0]])
    }

    @Test func subjectsMatchWholeWordsAcrossCaseAccentsAndSpacing() throws {
        let set = MailRuleSet([try Make.subject(["Paid", "café  menu", "оплата"], include: false)])
        #expect(!set.matches(address: Make.shop, subject: "PAID: thanks").isEmpty)
        #expect(!set.matches(address: Make.shop, subject: "This week’s CAFE menu").isEmpty)
        #expect(!set.matches(address: Make.shop, subject: "Оплата заказа").isEmpty)
        for subject in ["Unpaid invoice", "Prepaid", "menu", "Предоплата", "оплатаю", ""] {
            #expect(set.matches(address: Make.shop, subject: subject).isEmpty)
        }
    }

    @Test func incompleteRulesCannotBroadenToEveryMessage() throws {
        #expect(MailRule(match: .subject([], from: Make.shop), include: false) == nil)
        #expect(MailRule(match: .subject(["  ", "\n"], from: Make.shop), include: false) == nil)
        #expect(MailRule(match: .subject(["a"], from: Make.shop), include: false) == nil)
        #expect(MailRule(match: .sender("shop.example"), include: false) == nil)
        #expect(MailRule(match: .sender(Make.shop)) == nil)
        #expect(MailRule(match: .sender(Make.shop), category: "a\nb") == nil)
        let first = try Make.subject([" Weekly  digest ", "weekly digest", "news"], include: false)
        #expect(first.match == .subject(["Weekly digest", "news"], from: Make.shop))
        #expect(first.covers(try Make.subject(["NEWS", "weekly digest"], category: "Reading")))
        #expect(!first.covers(try Make.sender(include: false)))
    }

    @Test func suggestedPhrasesKeepThePartThatRepeats() {
        let others = ["Your weekly digest: December 12", "Your weekly digest: December 5", "Password changed"]
        #expect(
            SubjectText.suggestedPhrase(for: "Your weekly digest: December 19", comparedTo: others)
                == "Your weekly digest")
        #expect(SubjectText.suggestedPhrase(for: "Order 1842 shipped", comparedTo: []) == "shipped")
        #expect(SubjectText.suggestedPhrase(for: "12/19", comparedTo: []) == "12/19")
        #expect(SubjectText.suggestedPhrase(for: "", comparedTo: others).isEmpty)
    }

    @Test func rulesStayInTheirSpaceAndDamagedOnesAreIgnored() throws {
        let database = try MailDatabase()
        let rule = try Make.digests()
        _ = try database.save(rule, in: .work)
        #expect(try database.mailRules(in: .work).rules == [rule])
        #expect(try database.mailRules(in: .personal).rules.isEmpty)
        try database.put("damaged", in: .work, category: "mail-rule", key: UUID().uuidString)
        let loaded = try database.mailRules(in: .work)
        #expect(loaded.rules == [rule] && loaded.damaged)
        #expect(throws: MailRuleError.duplicate) { try database.save(Make.digests(category: nil), in: .work) }
        let edited = try #require(MailRule(id: rule.id, match: rule.match, include: true))
        #expect(throws: MailRuleError.changed) { try database.save(edited, in: .work) }
        _ = try database.save(edited, replacing: rule, in: .work)
        #expect(throws: MailRuleError.changed) { try database.delete(rule, in: .work) }
        #expect(throws: MailRuleError.changed) { try database.save(rule, replacing: rule, in: .work) }
        try database.delete(edited, in: .work)
        #expect(try database.mailRules(in: .work).rules.isEmpty)
    }
}
