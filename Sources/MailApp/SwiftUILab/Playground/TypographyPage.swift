import MailApp
import MailCore
import SwiftUI

struct TypographyPage: View {
    let state: PlaygroundState

    var body: some View {
        Specimen(
            title: "In an inbox row", detail: "All four inbox fonts together",
            increasedContrast: state.increasedContrast
        ) {
            DesignInboxRow(.replies, density: state.density, selection: .ordinary, unread: true)
        }
        ForEach(DesignFont.Surface.allCases, id: \.self) { surface in
            let fonts = state.catalog.fonts.filter { $0.surface == surface }
            Specimen(
                title: surface.title, detail: "The band is one line tall, measured between two lines of text.",
                increasedContrast: state.increasedContrast
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(fonts) { font in
                        if font.id != fonts.first?.id { Divider() }
                        FontSample(font: font).padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }
}

extension DesignFont.Surface {
    var title: String {
        switch self {
        case .inbox: "Inbox fonts"
        case .reader: "Reader fonts"
        }
    }
}

extension DesignFont {
    var sample: String {
        let thread = DesignMail.replies.thread(unread: true)
        return switch name {
        case "senderFont": thread.latest.sender
        case "listSubjectFont", "subjectFont": thread.subject
        case "previewFont": thread.preview
        case "metadataFont": "2 newer replies  ·  \(thread.latest.timestamp)"
        case "editorFont": "I’ll send it tonight. The rain stays in, and I turned the piano up a little."
        default: "The mix is almost there. Can you leave the rain in at the start? It sets up the piano so well."
        }
    }
}

private struct FontSample: View {
    let font: DesignFont
    @State private var oneLine: CGFloat?
    @State private var twoLines: CGFloat?

    private var lineHeight: CGFloat? {
        guard let oneLine, let twoLines else { return nil }
        return twoLines - oneLine
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(font.name).font(.callout.monospaced())
                Spacer()
                Text(lineHeight.map { "\($0.pointText) line" } ?? " ").font(.callout).monospacedDigit()
            }
            Text(font.sample)
                .font(font.font)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .top) { Rectangle().fill(.tint.opacity(0.12)).frame(height: lineHeight ?? 0) }
                .background {
                    probe("A") { oneLine = $0 }
                    probe("A\nA") { twoLines = $0 }
                }
            Text(font.usage).font(.callout).paneSecondary()
        }
        .accessibilityElement(children: .combine)
    }

    private func probe(_ text: String, measured: @escaping (CGFloat) -> Void) -> some View {
        Text(verbatim: text)
            .font(font.font)
            .fixedSize()
            .hidden()
            .onGeometryChange(for: CGFloat.self, of: \.size.height, action: measured)
    }
}
