import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ReaderSurfaceTests {
    struct Letter: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let markup: String
        var canvas: SampledColor?
        var corner: SampledColor?
        var marginInDarkMode: SampledColor?

        static let all = [
            Letter(testDescription: "unstyled", markup: "<p>Proofs</p><p><a href='https://example.org'>Map</a></p>"),
            Letter(
                testDescription: "unstyled with a black picture",
                markup: """
                    <img width="40" height="40" alt="" src="data:image/png;base64,\
                    iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC">
                    """,
                corner: .gray(0)),
            Letter(
                testDescription: "text color", markup: "<p style='color:#111111'>Proofs</p>",
                canvas: .gray(255), corner: .gray(255), marginInDarkMode: .gray(255)),
            Letter(
                testDescription: "newsletter",
                markup: "<body style='background:#f4f4f4; color:#111111; padding:20px'>Proofs</body>",
                canvas: .gray(244), corner: .gray(244)),
        ]
    }

    enum Place: CaseIterable {
        case conversation, reply, zen, zenReply, empty
    }

    @Test(arguments: Letter.all, [false, true])
    func mailKeepsItsPixelsOnTheListSurface(letter: Letter, dark: Bool) async throws {
        let app = try MailSurface(letter.markup, dark: dark)
        defer { app.close() }
        try await app.until { image in
            guard let page = app.page else { return false }
            let canvas = image.color(at: CGPoint(x: page.maxX - 8, y: page.midY))
            let corner = image.color(at: CGPoint(x: page.minX + 8, y: page.minY + 8))
            let surface = app.listSurface(in: image)
            let margin = dark ? letter.marginInDarkMode : nil
            return canvas == letter.canvas ?? surface && corner == letter.corner ?? surface
                && image.color(at: CGPoint(x: page.maxX + 8, y: page.midY)) == margin ?? surface
                && image.color(at: CGPoint(x: page.maxX + 16, y: page.midY)) == surface
        }
    }

    @Test(arguments: Place.allCases, [false, true])
    func oneSurfaceRunsFromTheHeaderThroughTheReply(place: Place, dark: Bool) async throws {
        let app = try MailSurface(place == .empty ? nil : "<p>Proofs</p>", dark: dark)
        defer { app.close() }
        let surface = app.listSurface(in: try app.image())
        let replying = place == .reply || place == .zenReply
        if place == .zen || place == .zenReply { app.workspace.run(.zen) }
        if replying { app.workspace.run(.reply) }
        try await app.until { image in
            let reply = app.reply
            guard (reply != nil) == replying, reply?.isDrawn(in: image, on: surface) != false else { return false }
            return (app.paneEdges + (reply?.emptyPoints ?? [])).allSatisfy { image.color(at: $0) == surface }
        }
    }
}

private struct MountedReply {
    let editor: CGRect

    var emptyPoints: [CGPoint] {
        [editor.minX - 6, editor.midX, editor.maxX - 6].map { CGPoint(x: $0, y: editor.midY) }
    }

    @MainActor
    func isDrawn(in image: SurfaceImage, on surface: SampledColor) -> Bool {
        let recipient = CGRect(x: editor.minX, y: editor.minY - 60, width: 240, height: 40)
        return image.strongestColor(in: recipient, on: surface).contrast(with: surface) > 7
    }
}

extension SampledColor {
    fileprivate static func gray(_ level: Int) -> SampledColor { SampledColor(red: level, green: level, blue: level) }
}

@MainActor
private final class MailSurface {
    private static let size = CGSize(width: 1220, height: 720)
    let workspace: Workspace
    private let window: NSWindow
    private let host: NSView

    init(_ markup: String?, dark: Bool) throws {
        let threads = markup.map { markup in
            let message = MailMessage(
                id: 1, sender: "Elena", address: "elena@example.org", timestamp: "", body: .html(markup),
                bodyText: "Proofs")
            return MailThread(id: 1, subject: "Proofs", preview: "Proofs", unread: false, latest: message)
        }
        workspace = Workspace(
            PreparedWorkspace(
                work: AccountMail(space: .work, threads: threads.map { [$0] } ?? []),
                personal: AccountMail(space: .personal, threads: []), file: nil, database: try MailDatabase()))
        _ = NSApplication.shared
        host = NSHostingView(
            rootView: MailWindow(workspace: workspace).environment(\._accessibilityReduceMotion, true)
                .backgroundStyle(.brown))
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        layout()
    }

    var page: CGRect? {
        find(MessageWebView.self, in: host).flatMap { body in
            body.alphaValue > 0 && !body.isLoading ? host.convert(body.bounds, from: body) : nil
        }
    }

    var reply: MountedReply? {
        guard let body = workspace.editor?.bodyView, body.window === window, let scroll = body.enclosingScrollView,
            !scroll.bounds.isEmpty
        else { return nil }
        return MountedReply(editor: host.convert(scroll.bounds, from: scroll))
    }

    var paneEdges: [CGPoint] {
        guard let pane else { return [.zero] }
        let divider = MailTheme(density: .comfortable).toolbarHeight
        let reader = stride(from: pane.minY + 2, to: pane.maxY - 2, by: 2)
            .filter { abs($0 - pane.minY - divider) > 2 }
            .map { CGPoint(x: pane.minX + 4, y: $0) }
        let listToolbar = CGPoint(x: pane.minX - 6, y: pane.minY + divider / 2)
        return workspace.zen ? reader : reader + [listToolbar]
    }

    func listSurface(in image: SurfaceImage) -> SampledColor {
        image.color(at: CGPoint(x: (pane?.minX ?? 0) - 20, y: Self.size.height - 40))
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    func image() throws -> SurfaceImage {
        layout()
        return try SurfaceImage(host)
    }

    func until(_ matches: (SurfaceImage) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !matches(try image()) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private var pane: CGRect? {
        find(NSSplitView.self, in: host)?.arrangedSubviews.last.map { host.convert($0.bounds, from: $0) }
    }

    private func find<Target: NSView>(_ type: Target.Type, in view: NSView) -> Target? {
        view as? Target ?? view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    private func layout() {
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
    }
}
