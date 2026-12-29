import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct FocusSetupViewTests {
    private let mail = [
        RuleTrial.first, RuleTrial.next, "Mira sent you a message", "Your order has shipped", "Weekly notes 12",
        "Weekly notes 13", "A walk through the East Wharf and three stops worth getting up early for this weekend",
    ]

    private func open(_ trial: RuleTrial, dark: Bool = false) -> RuleSheetWindow {
        trial.center.openFocusSetup()
        let sheet = RuleSheetWindow(AccountsView(accounts: trial.center))
        sheet.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return sheet
    }

    private func removal(_ setup: FocusSetup) -> String { "Remove \(setup.removalCount) from Focus" }

    private func waitForReview(_ sheet: RuleSheetWindow, in trial: RuleTrial) async throws {
        let setup = try #require(trial.center.focusSetup)
        try await trial.wait(in: sheet) {
            sheet.host.layoutSubtreeIfNeeded()
            return setup.step == .reviewing && sheet.button(removal(setup)) != nil
        }
        #expect(try !sheet.send(.return))
        #expect(trial.center.focusSetup?.step == .reviewing)
    }

    private func uncheck(_ box: SheetControl, byKey: Bool, in sheet: RuleSheetWindow) async throws {
        guard byKey else { return try box.press() }
        let reached = try await sheet.tab(to: box)
        #expect(reached == NSApp.isFullKeyboardAccessEnabled, "\(sheet.summary)")
        if reached { try sheet.pressSpace() } else { try box.press() }
    }

    private func click(_ count: Int) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: count, clickCount: count, pressure: 0))
    }

    private func returnKey(repeating: Bool) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: repeating, keyCode: 36))
    }

    @Test func returnCanSaveChoicesButOnlyCommandReturnCanApproveEarlierMail() async throws {
        try await RuleTrial.run { trial in
            let sheet = open(trial)
            defer { sheet.close() }
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            await sheet.layout()
            #expect(try sheet.send(.return))
            try await waitForReview(sheet, in: trial)
            #expect(try trial.workspace.inFocus(RuleTrial.first) && trial.other.inFocus(RuleTrial.first))
            #expect(try sheet.send(.return, .command))
            try await trial.wait(in: sheet) { !trial.center.presented }
            #expect(try !trial.workspace.inFocus(RuleTrial.first) && !trial.other.inFocus(RuleTrial.first))
        }
    }

    @Test(arguments: [Mailbox.drafts, .outbox, .reminders])
    func commandZRestoresReviewedMailFromACollectionWithoutStealingTextUndo(folder: Mailbox) async throws {
        try await RuleTrial.run { trial in
            let workspace = trial.workspace
            workspace.choose(folder)
            trial.center.openFocusSetup()
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            #expect(!setup.save() && setup.removeSelected())
            trial.center.closeFocusSetup()
            let undo = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                    context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
            #expect(workspace.enabled(.undo) && !workspace.handleKey(undo, editing: true))
            #expect(try !workspace.inFocus(RuleTrial.first))
            #expect(workspace.handleKey(undo, editing: false))
            #expect(try workspace.inFocus(RuleTrial.first) && !trial.other.inFocus(RuleTrial.first))
            #expect(workspace.mailbox == folder && !workspace.enabled(.undo))
        }
    }

    @Test func doubleClickingSaveOrHoldingReturnNeverRemovesMail() async throws {
        try await RuleTrial.run { trial in
            trial.center.openFocusSetup()
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            #expect(!setup.save() && setup.step == .reviewing)
            for event in [try click(2), try click(3), try returnKey(repeating: true)] {
                #expect(!setup.removeSelected(event: event))
                #expect(try trial.workspace.inFocus(RuleTrial.first) && trial.other.inFocus(RuleTrial.first))
            }
            #expect(!NSApplication.isRepeated(try returnKey(repeating: false)))
            #expect(setup.removeSelected(event: try click(1)))
            #expect(try !trial.workspace.inFocus(RuleTrial.first) && !trial.other.inFocus(RuleTrial.first))
        }
    }

    private func capture(_ sheet: RuleSheetWindow, _ name: String, buttons: [String]) async throws {
        await sheet.layout()
        #expect(sheet.host.fittingSize.width <= 530 && sheet.host.fittingSize.height <= 520)
        for title in buttons {
            let button = try #require(sheet.button(title), "No “\(title)” in \(sheet.summary)")
            #expect(sheet.host.bounds.contains(sheet.frame(of: button)) && button.isEnabled)
        }
        try sheet.saveImage(name)
    }

    @Test(arguments: [false, true])
    func theWholeSetupFitsALaptopAndWorksWithItsDefaultButtons(dark: Bool) async throws {
        try await RuleTrial.run(mail) { trial in
            let suffix = dark ? "-dark" : ""
            let sheet = open(trial, dark: dark)
            defer { sheet.close() }
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            try await capture(sheet, "setup" + suffix, buttons: ["Save", setup.closeTitle])
            let switches = sheet.switches
            #expect(switches.count == 2, "\(sheet.summary)")
            for toggle in switches {
                #expect(sheet.host.bounds.contains(sheet.frame(of: toggle)) && toggle.isOn)
            }
            try sheet.press("Save")
            try await waitForReview(sheet, in: trial)
            setup.accounts.first { $0.id == .work }?.kept = [try trial.other.offer(RuleTrial.next).target]
            try await trial.wait(in: sheet) { sheet.checkboxes.count { !$0.isOn } == 1 }
            try await capture(sheet, "review" + suffix, buttons: [removal(setup), setup.closeTitle])
            #expect(trial.workspace.inbox.threads.count == mail.count)
            try sheet.press(removal(setup))
            try await trial.wait(in: sheet) { !trial.center.presented }
            #expect(try !trial.workspace.inFocus(RuleTrial.first) && !trial.other.inFocus(RuleTrial.first))
            #expect(try !trial.workspace.inFocus(RuleTrial.next) && trial.other.inFocus(RuleTrial.next))
        }
    }

    @Test(arguments: [false, true])
    func checkboxesStartCheckedAndUncheckingOneSavesOnlyThatKind(byKey: Bool) async throws {
        try await RuleTrial.run([RuleTrial.first, "Your order has shipped"]) { trial in
            let sheet = open(trial)
            defer { sheet.close() }
            await sheet.layout()
            try await trial.wait(in: sheet) { sheet.checkboxes.count == 4 }
            let boxes = sheet.checkboxes
            let unchecked = boxes.filter { !$0.isOn }
            #expect(unchecked.isEmpty)
            let setup = try #require(trial.center.focusSetup)
            let box = try #require(boxes.first)
            try await uncheck(box, byKey: byKey, in: sheet)
            try await trial.wait(in: sheet) { setup.accounts.flatMap(\.skipped).count == 1 }
            try await trial.wait(in: sheet) { sheet.checkboxes.count { !$0.isOn } == 1 }
            let skipped = setup.accounts.flatMap(\.skipped)
            try sheet.press("Save")
            try await waitForReview(sheet, in: trial)
            let rules = trial.workspace.session.rules + trial.other.session.rules
            #expect(rules.count == 4 && rules.filter { $0.include == false }.map(\.match) == skipped)
        }
    }

    @Test func repeatedExamplesNameTheirAccount() async throws {
        try await RuleTrial.run { trial in
            let sheet = open(trial)
            defer { sheet.close() }
            await sheet.layout()
            try await trial.wait(in: sheet) { sheet.checkboxes.count == 2 }
            func expectOneForEachAccount(_ names: [String]) {
                let examples = MailSpace.allCases.map { space in
                    names.filter { $0.hasSuffix(", " + space.rawValue) }.map { $0.dropLast(space.rawValue.count) }
                }
                #expect(examples.allSatisfy { $0.count == 1 } && Set(examples).count == 1, "\(names)")
            }
            expectOneForEachAccount(sheet.checkboxes.map(\.name))
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            try sheet.press("Save")
            try await waitForReview(sheet, in: trial)
            expectOneForEachAccount(sheet.checkboxes.map(\.name))
            for space in MailSpace.allCases {
                #expect(sheet.button("Show preview of \(RuleTrial.first) in \(space.rawValue)") != nil)
            }
        }
    }

    private func dismiss(_ sheet: RuleSheetWindow, _ title: String, byKey: Bool) throws {
        _ = try #require(sheet.button(title), "No “\(title)” in \(sheet.summary)")
        guard byKey else { return try sheet.press(title) }
        #expect(try sheet.send(.escape))
    }

    @Test(arguments: [false, true])
    func escapeSkipsSetupAndKeepsEverythingDuringReview(byKey: Bool) async throws {
        try await RuleTrial.run { trial in
            let first = open(trial)
            try dismiss(first, "Not Now", byKey: byKey)
            try await trial.wait(in: first) { !trial.center.presented }
            first.close()
            #expect(trial.workspace.session.rules.isEmpty && !trial.workspace.offersFocusSetup)

            let sheet = open(trial)
            defer { sheet.close() }
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            try sheet.press("Save")
            try await waitForReview(sheet, in: trial)
            try dismiss(sheet, "Keep All", byKey: byKey)
            try await trial.wait(in: sheet) { !trial.center.presented }
            #expect(try trial.workspace.inFocus(RuleTrial.first) && trial.workspace.session.rules.count == 1)
            await trial.receive(RuleTrial.next)
            #expect(try !trial.workspace.inFocus(RuleTrial.next))
        }
    }

    @Test(arguments: [false, true])
    func anEmptySetupExplainsItselfAndReturnsToAccounts(byKey: Bool) async throws {
        try await RuleTrial.run([]) { trial in
            trial.center.openFocusSetup(fromAccounts: true)
            let sheet = RuleSheetWindow(AccountsView(accounts: trial.center))
            defer { sheet.close() }
            await sheet.layout()
            #expect(sheet.button("Save") == nil)
            #expect(try !sheet.send(.return))
            try dismiss(sheet, "Done", byKey: byKey)
            try await trial.wait(in: sheet) { trial.center.focusSetup == nil }
            #expect(trial.center.presented)
        }
    }

    @Test func rulesListsChoicesSeparately() async throws {
        try await RuleTrial.run(mail) { trial in
            trial.center.openFocusSetup()
            _ = trial.center.focusSetup?.save()
            trial.center.closeFocusSetup()
            trial.center.show(.rules)
            let sheet = RuleSheetWindow(AccountsView(accounts: trial.center))
            defer { sheet.close() }
            await sheet.layout()
            #expect(sheet.host.fittingSize.width <= 530 && sheet.host.fittingSize.height <= 520)
            try sheet.saveImage("rules-choices")
            #expect(trial.workspace.session.rules.count(where: \.isPreference) == 4)
        }
    }
}

@MainActor
@Suite(.serialized)
struct FocusSetupOfferTests {
    @Test(arguments: [false, true])
    func theOfferFitsTheNarrowestList(dark: Bool) async throws {
        try await RuleTrial.run { trial in
            let sheet = RuleSheetWindow(FocusSetupOffer(workspace: trial.workspace).frame(width: 285))
            defer { sheet.close() }
            #expect(sheet.host.fittingSize.width <= 285 && sheet.host.fittingSize.height < 130)
            sheet.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try sheet.saveImage(dark ? "offer-dark" : "offer")
        }
    }
}

extension HotkeyTests {
    @Test func theSetupOfferLeavesTheKeyboardAloneAndUndoWorksAfterCleanup() async throws {
        let mail = [RuleTrial.first, RuleTrial.next, "Mira sent you a message", "Your order has shipped"]
        try await RuleTrial.run(mail) { trial in
            trial.center.switchAccount(to: .personal)
            let workspace = trial.workspace
            let app = TestWindow(workspace: workspace)
            defer { app.close() }
            #expect(workspace.offersFocusSetup && !workspace.sheetPresented)
            try app.focus(ConversationTable.self)
            let selected = workspace.inbox.selected
            try app.press("j", 38)
            #expect(workspace.inbox.selected != selected)
            trial.center.openFocusSetup()
            let current = workspace.inbox.selected
            try app.press("e", 14)
            try app.press("j", 38)
            try app.press("A", 0, [.command, .shift])
            try app.press("k", 40, .command)
            try app.press("z", 6, .command)
            #expect(!workspace.palette && workspace.inbox.selected == current)
            #expect(workspace.session.mail.lastDestination == nil && workspace.inbox.threads.count == 4)
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            #expect(!setup.save() && setup.removeSelected())
            trial.center.closeFocusSetup()
            #expect(workspace.inbox.threads.count == 2 && !workspace.offersFocusSetup)
            try app.focus(ConversationTable.self)
            try app.press("z", 6, .command)
            #expect(workspace.inbox.threads.count == 4 && workspace.session.rules.count == 3)
        }
    }

    @Test func theSetupOfferNeverDisturbsAnOpenDraft() async throws {
        try await RuleTrial.run { trial in
            trial.center.switchAccount(to: .personal)
            let app = TestWindow(workspace: trial.workspace)
            defer { app.close() }
            try app.press("r", 15, .command)
            try app.focus(DraftText.BodyView.self)
            try app.insert("See you then.")
            let body = try #require(trial.workspace.editor?.bodyView)
            #expect(trial.workspace.offersFocusSetup && !trial.center.presented)
            trial.workspace.answerFocusSetup()
            app.host.layoutSubtreeIfNeeded()
            #expect(app.window.firstResponder === body && trial.workspace.editor?.draft.body == "See you then.")
        }
    }
}
