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
        let input = DocumentInput(
            markup: markup, width: theme.readerWidth, inset: theme.readerInset, fontSize: theme.messagePointSize)
        guard context.coordinator.loadedInput != input else { return }
        context.coordinator.loadedInput = input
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
                  padding: 0 \(input.inset)px \(input.inset)px;
                  max-width: \(input.width)px;
                  font: \(input.fontSize)px/1.55 -apple-system, sans-serif;
                  overflow-wrap: anywhere;
                }
                img, table { max-width: 100%; }
              </style>
            </head>
            <body>\(MessageContent.readingHTML(markup))</body>
            </html>
            """
        reader.loadHTMLString(document, baseURL: nil)
    }

    struct DocumentInput: Equatable {
        let markup: String
        let width: CGFloat
        let inset: CGFloat
        let fontSize: CGFloat
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedInput: DocumentInput?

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
