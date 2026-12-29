import MailCore
import SwiftUI

struct ReaderServices {
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var load: ([String], [String: Data], Bool) async -> [Int: ReaderImage] = { sources, inline, remote in
        await ReaderImages.load(sources, inline: inline, allowRemote: remote)
    }
    var access = ImageMode.ask
    var revision = 0
}

extension EnvironmentValues {
    @Entry var readerServices = ReaderServices()
}

struct PlainMessage: View {
    static let lineSpacing: CGFloat = 4
    let text: String
    @State private var linked: AttributedString?
    @Environment(\.mailTheme) private var theme
    @Environment(\.readerServices) private var services

    var body: some View {
        Group {
            if let linked { Text(linked) } else { Text(verbatim: text) }
        }
        .font(theme.messageFont)
        .lineSpacing(Self.lineSpacing)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let destination = ReaderLink.destination(url.absoluteString) else { return .discarded }
                services.open(destination)
                return .handled
            }
        )
        .task(id: text) {
            linked = nil
            let result = await Self.detectLinks(in: text)
            if !Task.isCancelled { linked = result }
        }
    }

    @concurrent
    static func detectLinks(in text: String) async -> AttributedString? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return nil }
        var value = AttributedString(text)
        var found = false
        detector.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            if Task.isCancelled {
                stop.pointee = true
                return
            }
            guard let match, let url = match.url, let destination = ReaderLink.destination(url.absoluteString),
                let range = Range(match.range, in: text), let indices = Range(range, in: value)
            else { return }
            value[indices].link = destination
            found = true
        }
        return found ? value : nil
    }
}
