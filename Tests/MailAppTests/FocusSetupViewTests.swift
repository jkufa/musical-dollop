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

    private func checkboxes(_ sheet: RuleSheetWindow) -> [NSButton] {
        sheet.controls.compactMap { $0 as? NSButton }.filter { button in
            (button.cell as? NSButtonCell)?.showsStateBy.isEmpty == false
        }
    }

    private func waitForReview(_ sheet: RuleSheetWindow, in trial: RuleTrial) async throws {
        try await trial.wait {
            sheet.host.layoutSubtreeIfNeeded()
            return trial.center.focusSetup?.step == .reviewing
                && sheet.button("\r")?.keyEquivalentModifierMask.contains(.command) == true
        }
    }

    private func pressSpace(on control: NSView, in sheet: RuleSheetWindow) throws {
        try #require(sheet.window.makeFirstResponder(control))
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: sheet.window.windowNumber, context: nil, characters: " ",
                    charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
            sheet.window.sendEvent(event)
        }
    }

    private func click(_ count: Int) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: count, clickCount: count, pressure: 0))
    }

    private func returnKey(repeating: Bool, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: repeating, keyCode: 36))
    }

    @Test func returnCanSaveChoicesButOnlyCommandReturnCanApproveEarlierMail() async throws {
        try await RuleTrial.run { trial in
            let sheet = open(trial)
            defer { sheet.close() }
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            await sheet.layout()
            #expect(try sheet.window.performKeyEquivalent(with: returnKey(repeating: false)))
            try await waitForReview(sheet, in: trial)
            #expect(try !sheet.window.performKeyEquivalent(with: returnKey(repeating: false)))
            #expect(try trial.workspace.inFocus(RuleTrial.first) && trial.other.inFocus(RuleTrial.first))
            let confirm = try returnKey(repeating: false, modifiers: .command)
            #expect(sheet.window.performKeyEquivalent(with: confirm))
            try await trial.wait { !trial.center.presented }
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

    private func capture(_ sheet: RuleSheetWindow, _ name: String) async throws {
        await sheet.layout()
        #expect(sheet.host.fittingSize.width <= 530 && sheet.host.fittingSize.height <= 520)
        for key in ["\r", "\u{1b}"] {
            let button = try #require(sheet.button(key))
            let frame = button.convert(button.bounds, to: sheet.host)
            #expect(sheet.host.bounds.contains(frame) && button.isEnabled)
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
            try await capture(sheet, "setup" + suffix)
            let switches = sheet.controls.compactMap { $0 as? NSSwitch }
            #expect(switches.count == 2)
            for toggle in switches {
                let frame = toggle.convert(toggle.bounds, to: sheet.host)
                #expect(sheet.host.bounds.contains(frame) && toggle.state == .on)
            }
            sheet.button("\r")?.performClick(nil)
            try await waitForReview(sheet, in: trial)
            setup.accounts.first { $0.id == .work }?.kept = [try trial.other.offer(RuleTrial.next).target]
            try await trial.wait { checkboxes(sheet).count { $0.state == .off } == 1 }
            try await capture(sheet, "review" + suffix)
            #expect(trial.workspace.inbox.threads.count == mail.count)
            sheet.button("\r")?.performClick(nil)
            try await trial.wait { !trial.center.presented }
            #expect(try !trial.workspace.inFocus(RuleTrial.first) && !trial.other.inFocus(RuleTrial.first))
            #expect(try !trial.workspace.inFocus(RuleTrial.next) && trial.other.inFocus(RuleTrial.next))
        }
    }

    @Test func checkboxesStartCheckedAndUncheckingOneSavesOnlyThatKind() async throws {
        try await RuleTrial.run([RuleTrial.first, "Your order has shipped"]) { trial in
            let sheet = open(trial)
            defer { sheet.close() }
            await sheet.layout()
            try await trial.wait { checkboxes(sheet).count == 4 }
            let boxes = checkboxes(sheet)
            #expect(boxes.allSatisfy { $0.state == .on })
            let setup = try #require(trial.center.focusSetup)
            try pressSpace(on: try #require(boxes.first), in: sheet)
            try await trial.wait { setup.accounts.flatMap(\.skipped).count == 1 }
            let skipped = setup.accounts.flatMap(\.skipped)
            sheet.button("\r")?.performClick(nil)
            try await waitForReview(sheet, in: trial)
            let rules = trial.workspace.session.rules + trial.other.session.rules
            #expect(rules.count == 4 && rules.filter { $0.include == false }.map(\.match) == skipped)
        }
    }

    @Test func escapeSkipsSetupAndKeepsEverythingDuringReview() async throws {
        try await RuleTrial.run { trial in
            let first = open(trial)
            first.button("\u{1b}")?.performClick(nil)
            try await trial.wait { !trial.center.presented }
            first.close()
            #expect(trial.workspace.session.rules.isEmpty && !trial.workspace.offersFocusSetup)

            let sheet = open(trial)
            defer { sheet.close() }
            let setup = try #require(trial.center.focusSetup)
            for account in setup.accounts { account.skipped = [.kind(.linkedInJobs)] }
            sheet.button("\r")?.performClick(nil)
            try await waitForReview(sheet, in: trial)
            sheet.button("\u{1b}")?.performClick(nil)
            try await trial.wait { !trial.center.presented }
            #expect(try trial.workspace.inFocus(RuleTrial.first) && trial.workspace.session.rules.count == 1)
            await trial.receive(RuleTrial.next)
            #expect(try !trial.workspace.inFocus(RuleTrial.next))
        }
    }

    @Test func anEmptySetupExplainsItselfAndReturnsToAccounts() async throws {
        try await RuleTrial.run([]) { trial in
            trial.center.openFocusSetup(fromAccounts: true)
            let sheet = RuleSheetWindow(AccountsView(accounts: trial.center))
            defer { sheet.close() }
            await sheet.layout()
            #expect(sheet.button("\r") == nil)
            sheet.button("\u{1b}")?.performClick(nil)
            try await trial.wait { trial.center.focusSetup == nil }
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
