import AppKit
import SwiftUI
import Testing
import WebKit

@testable import MailApp

@MainActor
final class PreviewWindow {
    private let window: NSWindow
    private let host: NSView

    init(_ workspace: Workspace) {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 0, y: -24_000, width: 1_260, height: 860),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let base = ReaderServices(open: { _ in Issue.record("The preview called the system link opener.") })
        let mail = NSHostingView(
            rootView: MailWindow(workspace: workspace).environment(\.readerServices, base)
                .environment(\.accessibilityEnabled, true))
        mail.sizingOptions = []
        host = mail
        window.contentView = host
        window.orderBack(nil)
        window.displayIfNeeded()
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    private func body(in view: NSView) -> WKWebView? {
        if let web = view as? WKWebView { return web }
        for child in view.subviews {
            if let web = body(in: child) { return web }
        }
        return nil
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private struct MissingImages: Error {
        let token: String
        let photos: Int
        let state: String
    }

    private func readerButtons() throws -> [NSButton] {
        let web = try #require(body(in: host))
        let scroller = try #require(web.enclosingScrollView)
        return descendants(scroller).compactMap { $0 as? NSButton }.filter { !($0 is NSPopUpButton) }
    }

    func clickNewsletterLink(until recorded: () -> Bool) async throws {
        let web = try #require(body(in: host))
        let location = try await web.callAsyncJavaScript(
            """
            const rect = document.links[0].getBoundingClientRect();
            return [rect.x + rect.width / 2, rect.y + rect.height / 2];
            """, contentWorld: .defaultClient)
        let point = try #require(location as? [Double])
        try #require(point.count == 2)
        let local = NSPoint(x: point[0], y: web.isFlipped ? point[1] : web.bounds.height - point[1])
        let target = web.convert(local, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: target, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { web.mouseDown(with: event) } else { web.mouseUp(with: event) }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while !recorded() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(15))
        }
        try #require(web.url?.absoluteString == "about:blank")
    }

    func pressLoad() throws {
        let document = try #require(body(in: host)?.navigationDelegate as? ReaderDocument)
        try #require(document.remote == .blocked)
        let buttons = try accessibleButtonsAroundMessage()
        let load = buttons.filter { $0.accessibilityLabel?() == "Load Remote Images" }
        let seen = buttons.map { "“\($0.accessibilityLabel?() ?? "")” \(type(of: $0))" }
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        try #require(load.count == 1, "\(version): \(seen)")
        try #require(load[0].isAccessibilityEnabled?() == true)
        try #require(load[0].accessibilityPerformPress?() == true)
    }

    private func accessibleButtonsAroundMessage() throws -> [AnyObject] {
        let web = try #require(body(in: host))
        let scroller = try #require(web.enclosingScrollView)
        let panes = Array(sequence(first: scroller as NSView, next: \.superview).prefix { $0 !== host }) + [host]
        let visible = host.convert(scroller.contentView.bounds, from: scroller.contentView).intersection(host.bounds)
        let message = host.convert(web.bounds, from: web)
        let step = 10.0
        let columns = Array(stride(from: visible.minX + step / 2, to: visible.maxX, by: step))
        let rows = Array(stride(from: visible.minY + step / 2, to: visible.maxY, by: step))
        let points = rows.flatMap { row in columns.map { NSPoint(x: $0, y: row) } }
        return points.filter { !message.contains($0) }.reduce(into: []) { found, point in
            let location = window.convertPoint(toScreen: host.convert(point, to: nil))
            let hits = panes.lazy.compactMap { $0.accessibilityHitTest(location) as AnyObject? }
            guard let element = hits.first(where: { $0.accessibilityRole?() == .button }),
                !found.contains(where: { $0 === element })
            else { return }
            found.append(element)
        }
    }

    func shield() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while try !readerButtons().contains(where: { !$0.isBordered }) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @discardableResult
    func newsletter(_ token: String, photos: Int) async throws -> WKWebView {
        let deadline = ContinuousClock.now + .seconds(8)
        var state = "Waiting for the reader"
        while ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if let web = body(in: host), web.alphaValue > 0, !web.isLoading, web.bounds.width > 300 {
                let script = """
                    const data = [...document.images].filter(img => img.naturalWidth && img.complete);
                    const photos = data.filter(img => img.naturalWidth === 960 && img.naturalHeight === 480 &&
                        img.src.startsWith("delight-image:") && img.getBoundingClientRect().width > 200);
                    const current = [...document.links].some(link => link.href.includes(token));
                    const height = Math.ceil(document.querySelector('delight-body')?.getBoundingClientRect().height);
                    if (current && data.some(img => img.naturalWidth === 80) &&
                        photos.length === wanted && data.length === wanted + 1 && height === innerHeight)
                        return 'ready';
                    return [current, data.length, photos.length, height, innerHeight].join(',');
                    """
                let result = try? await web.callAsyncJavaScript(
                    script, arguments: ["token": token, "wanted": photos], contentWorld: .defaultClient)
                state = result as? String ?? "Waiting for WebKit"
                if state == "ready" { return web }
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        throw MissingImages(token: token, photos: photos, state: state)
    }

    func capture(_ web: WKWebView, at url: URL) async throws {
        window.displayIfNeeded()
        let frame = host.convert(web.bounds, from: web)
        let visible = frame.intersection(host.bounds)
        try #require(visible.height > 300)
        let config = WKSnapshotConfiguration()
        config.rect = web.convert(visible, from: host)
        let message = try await web.takeSnapshot(configuration: config)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let target = NSRect(
            x: visible.minX, y: host.isFlipped ? host.bounds.height - visible.maxY : visible.minY,
            width: visible.width, height: visible.height)
        message.draw(in: target)
        NSGraphicsContext.restoreGraphicsState()
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url, options: .atomic)
    }
}
