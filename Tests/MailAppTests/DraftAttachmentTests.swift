import AppKit
import MailCore
import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct DraftAttachmentTests {
    @Test(
        arguments: [
            (0, "", "", "Empty draft", "New message"),
            (0, "Proofs", "", "No message text", "Proofs"),
            (1, "", "", "1 attachment", "1 attachment"),
            (2, "Proofs", " \n", "2 attachments", "Proofs · 2 attachments"),
            (2, "Proofs", "See you at ten.", "See you at ten.", "See you at ten."),
        ])
    func labelsDescribeWhatADraftHolds(
        count: Int, subject: String, body: String, listed: String, folded: String
    ) throws {
        var draft = Draft(space: .work)
        draft.subject = subject
        draft.body = body
        for number in 0..<count { try draft.attach(name: "\(number).txt", data: Data()) }
        #expect(draft.detail == listed)
        #expect(draft.foldedPreview == folded)
        #expect(draft.preview == folded)
    }

    @Test(arguments: [\Draft.recipient, \Draft.copies, \Draft.blindCopies])
    func anAddressedDraftIsNotCalledEmpty(field: WritableKeyPath<Draft, String> & Sendable) {
        var draft = Draft(space: .work)
        draft[keyPath: field] = "ari@example.com"
        #expect(draft.detail == "No message text")
    }

    @Test func listAndFoldedReplyShowAttachmentsAndSearchFollowsThem() throws {
        let workspace = Workspace()
        workspace.run(.reply)
        let editor = try #require(workspace.editor)
        for name in ["plan.txt", "proof.txt"] { try editor.draft.attach(name: name, data: Data()) }
        workspace.run(.fold)
        let folded = DraftWindow(DraftSurface(workspace: workspace))
        defer { folded.close() }
        #expect(try folded.control("Resume draft").text == editor.draft.subject + " · 2 attachments")

        workspace.choose(.drafts)
        let list = DraftWindow(CollectionList(workspace: workspace))
        defer { list.close() }
        #expect(try list.rowText(0) == [editor.draft.recipient, editor.draft.subject, "2 attachments"])
        workspace.session.collectionSearch = "attachments"
        #expect(workspace.rowCount == 1)
        editor.draft.attachments = nil
        #expect(workspace.rowCount == 0)
        workspace.session.collectionSearch = "no message"
        #expect(workspace.rowCount == 1)
    }

    @Test func attachButtonAddsFilesAndEachOneCanBeRemoved() async throws {
        let folder = URL.currentDirectory().appending(path: ".local/tests/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) } }
        let workspace = Workspace()
        workspace.run(.compose)
        let editor = try #require(workspace.editor)
        for name in ["plan.txt", "proof.txt"] {
            let file = folder.appending(path: name)
            try Data(name.utf8).write(to: file)
            let window = DraftWindow(DraftSurface(workspace: workspace), attachment: .success(file))
            defer { window.close() }
            try window.press("Attach file")
            await editor.importTask?.value
            try await window.settle()
            #expect(try window.control("Remove " + name).isEnabled)
            #expect(try window.control("Attach file").isEnabled)
        }
        #expect(editor.draft.attachments?.map(\.data) == ["plan.txt", "proof.txt"].map { Data($0.utf8) })

        let window = DraftWindow(DraftSurface(workspace: workspace))
        defer { window.close() }
        try window.press("Remove plan.txt")
        try await window.settle()
        #expect(editor.draft.attachments?.map(\.name) == ["proof.txt"])
        #expect(!window.controls.contains { $0.name == "Remove plan.txt" })
        try window.press("Remove proof.txt")
        try await window.settle()
        #expect(editor.draft.attachments?.isEmpty == true)
        #expect(!window.controls.contains { $0.name.hasPrefix("Remove ") })
    }

    @Test func aFailedChoiceExplainsItselfAndLeavesTheDraftAlone() async throws {
        let workspace = Workspace()
        workspace.run(.compose)
        let editor = try #require(workspace.editor)
        editor.draft.body = "See you at ten."
        let before = editor.draft
        let window = DraftWindow(
            DraftSurface(workspace: workspace), attachment: .failure(CocoaError(.fileReadNoPermission)))
        defer { window.close() }
        try window.press("Attach file")
        try await window.settle()
        #expect(try window.sheetText.contains("Can’t add file"))
        try window.answer("OK")
        try await window.settle()
        #expect(!editor.importFailed)
        #expect(editor.draft == before)
    }

    @Test func discardAsksFirstAndRemovesOnlyTheOpenDraft() async throws {
        let workspace = Workspace()
        let other = workspace.library.start(Draft(space: .work))
        workspace.run(.compose)
        let editor = try #require(workspace.editor)
        editor.draft.body = "See you at ten."
        try editor.draft.attach(name: "proof.txt", data: Data([1]))
        let before = editor.draft
        let window = DraftWindow(DraftSurface(workspace: workspace))
        defer { window.close() }

        try window.press("Discard draft")
        try await window.settle()
        #expect(try window.sheetText.contains("Discard this draft?"))
        #expect(workspace.drafts.count == 2)
        try window.answer("Cancel")
        try await window.settle()
        #expect(workspace.editor === editor)
        #expect(editor.draft == before)
        #expect(workspace.drafts.count == 2)

        try window.press("Discard draft")
        try await window.settle()
        try window.answer("Discard draft")
        try await window.settle()
        #expect(workspace.editor == nil)
        #expect(workspace.drafts.map(\.id) == [other.id])
    }
}

private final class SheetRecorder: NSWindow {
    private(set) var presented: NSWindow?
    private var finish: ((NSApplication.ModalResponse) -> Void)?

    override func beginSheet(
        _ sheetWindow: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {
        (presented, finish) = (sheetWindow, handler)
    }

    override func endSheet(_ sheetWindow: NSWindow) { endSheet(sheetWindow, returnCode: .stop) }

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        guard presented === sheetWindow else { return }
        let handler = finish
        (presented, finish) = (nil, nil)
        handler?(returnCode)
    }
}

@MainActor
private struct DraftWindow {
    private let window: SheetRecorder
    private let host: NSView

    init(_ content: some View, attachment: Result<URL, any Error>? = nil) {
        _ = NSApplication.shared
        let size = CGSize(width: 600, height: 502)
        host = NSHostingView(
            rootView: content.frame(width: size.width, height: size.height, alignment: .bottom)
                .environment(\.suppliedAttachment, attachment)
                .environment(\._accessibilityReduceMotion, true)
                .environment(\.accessibilityEnabled, true))
        window = SheetRecorder(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    var controls: [SheetControl] {
        host.layoutSubtreeIfNeeded()
        return SheetControl.all(in: host) + scrolledControls
    }

    private var scrolledControls: [SheetControl] {
        let scrolls: [NSScrollView] = views(in: host)
        let points = scrolls.flatMap { scroll in
            stride(from: scroll.bounds.minX, to: scroll.bounds.maxX, by: 10).map { offset in
                scroll.convert(NSPoint(x: offset, y: scroll.bounds.midY), to: nil)
            }
        }
        return points.reduce(into: []) { found, point in
            guard let element = host.accessibilityHitTest(window.convertPoint(toScreen: point)) as? NSObject else {
                return
            }
            let control = SheetControl(element)
            if !found.contains(where: control.matches) { found.append(control) }
        }
    }

    func control(_ name: String) throws -> SheetControl {
        let found = controls
        return try #require(found.first { $0.name == name }, "No “\(name)” in \(found.map(\.summary))")
    }

    func press(_ name: String) throws { try control(name).press() }

    var sheetText: String {
        get throws { try sheetViews(NSTextField.self).map(\.stringValue).joined(separator: "\n") }
    }

    func answer(_ title: String) throws {
        let buttons = try sheetViews(NSButton.self)
        let button = try #require(buttons.first { $0.title == title }, "No “\(title)” in \(buttons.map(\.title))")
        try window.endSheet(#require(window.presented), returnCode: NSApplication.ModalResponse(button.tag))
    }

    private func sheetViews<ViewType: NSView>(_: ViewType.Type) throws -> [ViewType] {
        try views(in: #require(window.presented?.contentView, "No confirmation was presented"))
    }

    private func views<ViewType: NSView>(in view: NSView) -> [ViewType] {
        [view as? ViewType].compactMap(\.self) + view.subviews.flatMap { views(in: $0) }
    }

    func rowText(_ row: Int) throws -> [String] {
        let tables: [NSTableView] = views(in: host)
        let view = try #require(tables.first?.rowView(atRow: row, makeIfNecessary: true))
        view.layoutSubtreeIfNeeded()
        return SheetControl.all(in: view).map(\.text).filter { !$0.isEmpty }
    }

    func settle() async throws {
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(5))
            RunLoop.letSwiftUIApplyPendingState()
            host.layoutSubtreeIfNeeded()
        }
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
