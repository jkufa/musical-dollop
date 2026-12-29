import MailCore
import Observation
import SwiftUI
import WebKit

nonisolated struct PageEdges: Equatable {
    static let nearest: CGFloat = 8
    static let mostElements = 4_000
    var color: SRGB?
    let sides: Bool
    let top: Bool
    let bottom: Bool

    func insets(sides beside: CGFloat, ends: CGFloat) -> EdgeInsets {
        EdgeInsets(
            top: top ? ends : 0, leading: sides ? beside : 0, bottom: bottom ? ends : 0, trailing: sides ? beside : 0)
    }
}

@Observable
final class ReaderDocument: NSObject {
    enum RemoteImages { case unavailable, blocked, loading, failed }

    private(set) var landmarks: Landmarks?
    private(set) var height: CGFloat = 24
    private(set) var crowdedEdges: PageEdges?
    private(set) var remote = RemoteImages.unavailable
    private(set) var failure: (input: ReaderInput, text: String)?

    private weak var view: MessageWebView?
    @ObservationIgnored private var services = ReaderServices()
    private var input: ReaderInput?
    private var generation = ""
    private var navigation: WKNavigation?
    private var expectingDocument = false
    @ObservationIgnored private var prepared: ReaderPage?
    @ObservationIgnored private var dark = false
    @ObservationIgnored private var displayed = false
    private var assets: [String: ReaderImage] = [:]
    private var work: Task<Void, Never>?
    private var loading: Set<ObjectIdentifier> = []
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var arrivedWhileReading = false

    func makeView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(self, forURLScheme: "delight-image")
        let controller = configuration.userContentController
        controller.add(self, contentWorld: .defaultClient, name: "reader")
        for source in [PageColors.script, ReaderInput.observer] {
            controller.addUserScript(
                WKUserScript(
                    source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        let reader = MessageWebView(frame: .zero, configuration: configuration)
        reader.navigationDelegate = self
        reader.allowsLinkPreview = false
        view = reader
        return reader
    }

    func detach(_ reader: WKWebView) {
        reader.navigationDelegate = nil
        let controller = reader.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "reader", contentWorld: .defaultClient)
        controller.removeAllUserScripts()
        guard reader === view else { return }
        invalidate()
        view = nil
        input = nil
    }

    private func invalidate() {
        generation = ""
        work?.cancel()
        work = nil
        navigation = nil
        expectingDocument = false
        prepared = nil
        displayed = false
        landmarks = nil
        crowdedEdges?.color = nil
        (reading, arrivedWhileReading) = (false, false)
        assets = [:]
        loading.removeAll()
        view?.clearLinks()
        view?.stopLoading()
    }

    func show(_ input: ReaderInput, services: ReaderServices, dark: Bool) {
        self.dark = dark
        updateAppearance()
        let arrived = services.revision != self.services.revision
        self.services = services
        guard self.input != input else {
            if arrived, displayed, input.access == .background { loadImages(allowRemote: false) }
            return
        }
        invalidate()
        self.input = input
        view?.setAccessibilityLabel("Message from \(input.message.sender), \(input.message.timestamp)")
        generation = UUID().uuidString
        view?.alphaValue = 0
        work = Task { [weak self, generation] in
            guard !Task.isCancelled else { return }
            self?.remote = .unavailable
            self?.failure = nil
            let result = await input.prepare(generation: generation)
            guard let self, generation == self.generation, let view else { return }
            guard let result else { return fail() }
            prepared = result
            updateAppearance()
            expectingDocument = true
            navigation = view.loadHTMLString(result.text, baseURL: nil)
            if navigation == nil { fail() }
        }
    }

    private func updateAppearance() {
        let follows = prepared?.html.followsAppearance ?? true
        view?.appearance = NSAppearance(named: dark && follows ? .darkAqua : .aqua)
        view?.linkRing.needsDisplay = true
    }

    func loadRemoteImages() {
        guard input?.access == .ask, remote == .blocked || remote == .failed else { return }
        remote = .loading
        loadImages(allowRemote: true)
    }

    private func loadImages(allowRemote: Bool) {
        guard !reading else {
            arrivedWhileReading = true
            return
        }
        guard let prepared, !prepared.html.images.isEmpty, let input else { return }
        let sources = prepared.html.images.enumerated().map { index, source in
            prepared.trackers.contains(index) || assets[asset(index)] != nil ? "" : source
        }
        guard sources.contains(where: { !$0.isEmpty }) else { return }
        let loader = services.load
        reading = true
        work = Task { [weak self, generation] in
            guard !Task.isCancelled else { return }
            let images = await loader(sources, input.message.inlineImages ?? [:], allowRemote)
            guard let self, generation == self.generation, let view else { return }
            defer { finishReading() }
            let external = sources.indices.filter { sources[$0].prefix(8).lowercased() == "https://" }
            if external.isEmpty {
                remote = .unavailable
                if images.isEmpty, assets.isEmpty, prepared.html.text.isEmpty { return fail() }
            } else if allowRemote {
                remote = external.contains { images[$0] != nil } ? .unavailable : .failed
            } else {
                remote = input.access == .ask ? .blocked : .unavailable
            }
            guard !images.isEmpty else { return }
            for (index, image) in images {
                assets[asset(index)] = image
            }
            view.callAsyncJavaScript(
                "window.showImages(generation, indices)",
                arguments: ["generation": generation, "indices": Array(images.keys)],
                in: nil, in: .defaultClient, completionHandler: nil)
        }
    }

    private func finishReading() {
        reading = false
        guard arrivedWhileReading else { return }
        arrivedWhileReading = false
        loadImages(allowRemote: false)
    }

    private func asset(_ index: Int) -> String { "delight-image://asset/\(generation)/\(index)" }

    private func fail() {
        guard let input, !generation.isEmpty else { return }
        let text = input.message.bodyText ?? prepared?.html.text ?? ""
        failure = (input, text.isEmpty ? "This message couldn’t be displayed." : text)
        invalidate()
    }
}

extension ReaderDocument: WKScriptMessageHandler {
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view, message.webView === view, message.frameInfo.isMainFrame,
            let report = message.body as? [String: Any], report["generation"] as? String == generation,
            !generation.isEmpty
        else { return }
        if let offset = report["reveal"] as? Double, offset.isFinite,
            (-LinkRing.margin...height).contains(offset)
        {
            let extent = report["extent"] as? Double ?? 30
            guard extent.isFinite, extent > 0 else { return }
            let span = min(extent, view.enclosingScrollView?.contentSize.height ?? height)
            let top = view.isFlipped ? offset : height - offset - span
            view.enclosingScrollView?.beginReaderNavigation()
            view.scrollToVisible(NSRect(x: 0, y: top, width: 1, height: span))
        }
        if let ring = report["ring"] as? [[Double]] { view.showRing(ring.compactMap(Self.shape)) }
        guard let measured = report["height"] as? Double else { return }
        guard measured.isFinite, (0...100_000).contains(measured) else { return fail() }
        if let tops = report["tops"] as? [Double], tops.count <= Landmarks.limit, tops.allSatisfy(\.isFinite) {
            landmarks = Landmarks(tops: tops.map { CGFloat($0) }, height: measured)
        }
        let proposed = max(1, ceil(measured))
        if height != proposed { height = proposed }
        let edges = (report["page"] as? [String: Any]).flatMap(Self.edges)
        if crowdedEdges != edges { crowdedEdges = edges }
        view.alphaValue = 1
        view.findVisibleLink()
    }

    private static func edges(_ page: [String: Any]) -> PageEdges? {
        guard let color = page["color"] as? [Double], color.count == 3, color.allSatisfy((0...255).contains),
            let sides = page["sides"] as? Bool, let top = page["top"] as? Bool, let bottom = page["bottom"] as? Bool
        else { return nil }
        return PageEdges(
            color: SRGB(red: color[0] / 255, green: color[1] / 255, blue: color[2] / 255), sides: sides, top: top,
            bottom: bottom)
    }

    private static func shape(_ sides: [Double]) -> LinkRing.Shape? {
        guard sides.count == 7, sides.allSatisfy(\.isFinite) else { return nil }
        return LinkRing.Shape(
            box: CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]), topInset: sides[4],
            bottomInset: sides[5], corner: sides[6])
    }
}

extension ReaderDocument: WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard webView === view, let url = task.request.url, let asset = assets[url.absoluteString] else {
            task.didFailWithError(URLError(.resourceUnavailable))
            return
        }
        let identity = ObjectIdentifier(task)
        loading.insert(identity)
        task.didReceive(
            URLResponse(
                url: url, mimeType: asset.mimeType, expectedContentLength: asset.data.count,
                textEncodingName: nil))
        guard loading.contains(identity) else { return }
        task.didReceive(asset.data)
        guard loading.remove(identity) != nil else { return }
        task.didFinish()
    }

    func webView(_: WKWebView, stop task: any WKURLSchemeTask) {
        loading.remove(ObjectIdentifier(task))
    }
}

extension ReaderDocument: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard view === webView, !generation.isEmpty, let url = action.request.url else {
            return decisionHandler(.cancel)
        }
        if expectingDocument, action.targetFrame?.isMainFrame == true,
            action.navigationType == .other, url.absoluteString == "about:blank"
        {
            expectingDocument = false
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        guard webView.alphaValue > 0, action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
            action.targetFrame?.isMainFrame != false, !action.shouldPerformDownload,
            let destination = ReaderLink.destination(url.absoluteString)
        else { return }
        services.open(destination)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard view === webView, let navigation, self.navigation === navigation else { return }
        displayed = true
        loadImages(allowRemote: false)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError _: any Error) {
        if view === webView, let navigation, self.navigation === navigation { fail() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError _: any Error) {
        if view === webView, let navigation, self.navigation === navigation { fail() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if view === webView { fail() }
    }
}
