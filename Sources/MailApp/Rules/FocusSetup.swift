import AppKit
import MailCore

@Observable
final class FocusSetup {
    struct Group: Identifiable {
        let preference: MailRule
        let items: [FocusCleanup.Item]

        var id: MailRule.ID { preference.id }
    }

    @Observable
    final class Account: Identifiable {
        let workspace: Workspace
        fileprivate(set) var samples: [MailSample]
        var included: Bool
        var skipped: Set<MailSample.ID>
        fileprivate(set) var cleanup: FocusCleanup?
        var kept: Set<MailTarget> = []

        var id: MailSpace { workspace.space }
        var name: String { workspace.space.rawValue + " · " + workspace.sender }

        init(_ workspace: Workspace, now: Date) {
            self.workspace = workspace
            included = workspace.session.includedInFocusSetup ?? true
            let samples = workspace.session.mail.samples(among: workspace.session.rules, now: now)
            self.samples = samples
            skipped = Self.skipped(in: samples)
        }

        fileprivate static func skipped(in samples: [MailSample]) -> Set<MailSample.ID> {
            Set(samples.filter { $0.preference?.include == false }.map(\.id))
        }

        var composing: Bool { workspace.editor != nil }
        var selected: Set<MailTarget> {
            guard !composing else { return [] }
            return Set(cleanup?.items.map(\.id) ?? []).subtracting(kept)
        }

        var groups: [Group] {
            let items = cleanup?.items ?? []
            var seen: Set<MailRule.ID> = []
            return items.map(\.preference).filter { seen.insert($0.id).inserted }.map { preference in
                Group(preference: preference, items: items.filter { $0.preference.id == preference.id })
            }
        }
    }

    enum Step { case choosing, reviewing }

    let accounts: [Account]
    let revisiting: Bool
    let returnsToAccounts: Bool
    private(set) var step = Step.choosing
    private var completed: Set<MailSpace> = []
    private var failure: String?

    var problem: String? {
        guard let failure else { return nil }
        let names = accounts.filter { completed.contains($0.id) }.map(\.id.rawValue)
        return names.isEmpty ? failure : "Saved \(names.formatted()). " + failure
    }

    var closeTitle: String {
        if !completed.isEmpty { return "Close" }
        if step == .reviewing { return "Keep All" }
        return revisiting ? "Cancel" : "Not Now"
    }

    init(_ workspaces: [Workspace], returnsToAccounts: Bool, now: Date = .now) {
        accounts = workspaces.map { Account($0, now: now) }
        revisiting = workspaces.allSatisfy(\.session.answeredFocusSetup)
        self.returnsToAccounts = returnsToAccounts
    }

    var isEmpty: Bool { accounts.allSatisfy(\.samples.isEmpty) }
    var saving: [Account] { accounts.filter { $0.included && !$0.samples.isEmpty } }
    var reviewing: [Account] { accounts.filter { $0.included && $0.cleanup?.items.isEmpty == false } }
    var removalCount: Int { reviewing.map(\.selected.count).reduce(0, +) }
    var canRetryExceptions: Bool {
        failure != nil && removalCount == 0 && reviewing.contains { !$0.composing && !$0.kept.isEmpty }
    }

    func skip() {
        guard completed.isEmpty else { return }
        for account in accounts where !account.samples.isEmpty && !account.workspace.session.answeredFocusSetup {
            account.workspace.answerFocusSetup()
        }
    }

    func save(now: Date = .now) -> Bool {
        guard step == .choosing else { return false }
        failure = nil
        for account in accounts where !account.samples.isEmpty {
            do {
                if !account.included {
                    if account.workspace.session.includedInFocusSetup != false {
                        try account.workspace.recordFocusSetup(included: false)
                        completed.insert(account.id)
                    }
                    continue
                }
                account.samples = try account.workspace.saveFocusChoices(
                    account.samples, skipping: account.skipped, now: now)
                completed.insert(account.id)
            } catch {
                failure = "Couldn’t save choices for \(account.id.rawValue). Try again."
                if case MailRuleError.changed = error { reload(account, now: now) }
                return false
            }
        }
        for account in saving {
            let hidden = account.samples.compactMap(\.preference).filter { $0.include == false }
            do {
                account.cleanup = try account.workspace.focusCleanup(for: Set(hidden.map(\.id)), now: now)
            } catch {
                failure = "Couldn’t review earlier mail for \(account.id.rawValue). Try again."
                return false
            }
        }
        guard !reviewing.isEmpty else { return true }
        completed.removeAll()
        step = .reviewing
        return false
    }

    private func reload(_ account: Account, now: Date) {
        let workspace = account.workspace
        workspace.reloadRules()
        account.samples = workspace.session.mail.samples(among: workspace.session.rules, now: now)
        account.skipped = Account.skipped(in: account.samples)
        failure = "Your choices for \(account.id.rawValue) changed. Check them and save again."
    }

    func removeSelected(now: Date = .now, event: NSEvent? = NSApp?.currentEvent) -> Bool {
        guard step == .reviewing, removalCount > 0 || canRetryExceptions, !NSApplication.isRepeated(event) else {
            return false
        }
        failure = nil
        for account in reviewing where !account.composing {
            guard let cleanup = account.cleanup else { continue }
            do {
                try account.workspace.removeFromFocus(account.selected, of: cleanup)
                account.cleanup = nil
                completed.insert(account.id)
            } catch MailRuleError.stalePreview {
                refresh(account, showing: cleanup, now: now)
                return false
            } catch {
                failure =
                    (error as? MailRuleError) == .damaged
                    ? Workspace.describeRule(error) : "Couldn’t update \(account.id.rawValue). Try again."
                return false
            }
        }
        return true
    }

    private func refresh(_ account: Account, showing previous: FocusCleanup, now: Date) {
        account.workspace.reloadRules()
        do {
            account.cleanup = try account.workspace.focusCleanup(
                for: Set(previous.items.map(\.preference.id)), now: now
            )
            .limited(to: Set(previous.items.map(\.id)))
            failure = "Your rules changed in \(account.id.rawValue). Check the list and try again."
        } catch {
            failure = "Couldn’t update \(account.id.rawValue). Try again."
        }
    }
}

extension Workspace {
    var offersFocusSetup: Bool {
        guard let connection, !connection.disconnected, !session.answeredFocusSetup else { return false }
        return session.mail.hasSamples(among: session.rules)
    }

    func answerFocusSetup() {
        do {
            try recordFocusSetup(included: true)
        } catch {
            storageWarning = "Couldn’t save this choice. Delight may ask again."
        }
    }

    fileprivate func recordFocusSetup(included: Bool) throws {
        guard let database, connection?.disconnected == false else { throw MailStoreError.database }
        try database.answerFocusSetup(in: space, included: included)
        session.includedInFocusSetup = included
    }

    fileprivate func reloadRules() {
        do {
            if let database { session.rules = try database.mailRules(in: space).rules }
        } catch {
            storageWarning = "Couldn’t load your rules. Try again."
        }
    }

    fileprivate func saveFocusChoices(
        _ samples: [MailSample], skipping skipped: Set<MailSample.ID>, now: Date
    ) throws -> [MailSample] {
        guard let database, connection?.disconnected == false else { throw MailStoreError.database }
        let choices = samples.map { FocusChoice($0, keep: !skipped.contains($0.id)) }
        session.rules = try database.save(choices, in: space, now: now)
        session.includedInFocusSetup = true
        session.notice = MailNotice("Focus choices saved.")
        return samples.map { $0.saved(among: session.rules) }
    }

    fileprivate func focusCleanup(for preferences: Set<MailRule.ID>, now: Date) throws -> FocusCleanup {
        guard let database else { throw MailStoreError.database }
        return session.mail.focusCleanup(
            among: session.rules, for: preferences, protecting: try database.awakenedThreads(in: space), now: now)
    }

    fileprivate func removeFromFocus(_ targets: Set<MailTarget>, of cleanup: FocusCleanup) throws {
        guard let database, connection?.disconnected == false, editor == nil else { throw MailStoreError.invalidChange }
        let change = try database.apply(cleanup, removing: targets, in: space)
        guard change.hasChanges else {
            session.notice = MailNotice("That mail changed, so it stays in Focus.")
            return
        }
        session.cancelSearch()
        session.mail.apply(change)
        if inbox.selected == nil { session.zen = false }
        guard change.removed > 0 else {
            session.notice = MailNotice("Kept the reviewed mail in Focus.", undoFiling: true)
            return
        }
        let count = change.removed == 1 ? "1 email" : "\(change.removed) emails"
        let rest = change.skipped == 0 ? "" : " The rest changed and stayed."
        session.notice = MailNotice(count + " removed from Focus." + rest, undoFiling: true)
    }
}

extension AccountCenter {
    private var connectedInOrder: [Workspace] {
        let ordered = MailSpace.allCases.compactMap { connected[$0] }
        return ordered.filter { $0 === current } + ordered.filter { $0 !== current }
    }

    func openFocusSetup(fromAccounts: Bool = false) {
        guard !connectedInOrder.isEmpty else { return }
        focusSetup = FocusSetup(connectedInOrder, returnsToAccounts: fromAccounts)
        presented = true
    }

    func offerFocusSetup(for provider: MailProvider) {
        guard presented, connected[provider.space]?.offersFocusSetup == true else { return }
        openFocusSetup(fromAccounts: true)
    }

    func closeFocusSetup() {
        let returns = focusSetup?.returnsToAccounts == true
        focusSetup = nil
        if !returns { presented = false }
    }
}

extension NSApplication {
    static func isRepeated(_ event: NSEvent? = NSApp?.currentEvent) -> Bool {
        if let event, event.type == .keyDown { return event.isARepeat }
        return JevMessageActions.isRepeatedClick(event)
    }
}
