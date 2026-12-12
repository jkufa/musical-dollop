import MailCore
import SwiftUI
import WebKit

struct HTMLMessage: NSViewRepresentable {
    let markup: String
    @Environment(\.mailTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let reader = WKWebView(frame: .zero, configuration: configuration)
        reader.navigationDelegate = context.coordinator
        reader.setAccessibilityLabel("Message body")
        return reader
    }

    func updateNSView(_ reader: WKWebView, context: Context) {
        reader.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let document = """
            <!doctype html>
            <html>
            <head>
              <meta charset="utf-8">
              <meta http-equiv="Content-Security-Policy"
                content="default-src 'none'; style-src 'unsafe-inline'; img-src data:;
                  base-uri 'none'; form-action 'none'">
              <meta name="color-scheme" content="light dark">
              <style>
                body {
                  margin: 0 auto;
                  padding: 0 \(theme.readerInset)px \(theme.readerInset)px;
                  max-width: \(theme.readerWidth)px;
                  font: \(theme.messagePointSize)px/1.55 -apple-system, sans-serif;
                  overflow-wrap: anywhere;
                }
                img, table { max-width: 100%; }
              </style>
            </head>
            <body>\(MessageContent.readingHTML(markup))</body>
            </html>
            """
        guard context.coordinator.loadedDocument != document else { return }
        context.coordinator.loadedDocument = document
        reader.loadHTMLString(document, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedDocument: String?

        func webView(
            _: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            let isLocalDocument =
                action.targetFrame?.isMainFrame == true
                && action.navigationType == .other
                && action.request.url?.absoluteString == "about:blank"
            decisionHandler(isLocalDocument ? .allow : .cancel)
        }
    }
}
