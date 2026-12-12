import MailCore
import SwiftUI

struct ThreadReader: View {
    let thread: MailThread
    let reading: Bool
    let replying: Bool
    @State private var position = ScrollPosition(edge: .top)
    @FocusState private var focused: Bool
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Group {
            if thread.messages.count == 1, case .html(let markup) = thread.latest.body {
                VStack(spacing: 0) {
                    column {
                        subject
                        MessageHeader(message: thread.latest, expanded: true)
                    }
                    HTMLMessage(markup: markup)
                        .focused($focused)
                }
            } else {
                ScrollView {
                    column {
                        subject
                        ForEach(thread.messages) { message in
                            ConversationMessage(message: message, latest: message.id == thread.latest.id)
                        }
                    }
                    .padding(.bottom, theme.readerInset)
                }
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.containerSize.height
                } action: { _, _ in
                    if replying { position.scrollTo(edge: .bottom) }
                }
                .focused($focused)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.background)
        .onChange(of: reading, initial: true) { _, reading in focused = reading }
    }

    private var subject: some View {
        Text(verbatim: thread.subject)
            .font(theme.subjectFont)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 6)
    }

    private func column(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: theme.readerWidth, alignment: .leading)
            .padding(.horizontal, theme.readerInset)
            .padding(.top, theme.readerInset)
            .frame(maxWidth: .infinity)
    }
}

private struct ConversationMessage: View {
    let message: MailMessage
    let latest: Bool
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if latest {
                MessageHeader(message: message, expanded: true)
            } else {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        expanded.toggle()
                    }
                } label: {
                    MessageHeader(message: message, expanded: expanded, collapsible: true)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .help(expanded ? "Collapse message" : "Expand message")
            }

            if latest || expanded {
                messageBody
                    .padding(.bottom, 20)
            }

            if !latest {
                Divider()
            }
        }
    }

    @ViewBuilder private var messageBody: some View {
        switch message.body {
        case .plain(let text):
            Text(verbatim: text)
                .font(theme.messageFont)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .html(let markup):
            HTMLMessage(markup: markup)
                .frame(height: 360)
        }
    }
}

private struct MessageHeader: View {
    let message: MailMessage
    let expanded: Bool
    var collapsible = false
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: initials)
                .font(theme.metadataFont.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(.quaternary, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(verbatim: message.sender)
                        .font(theme.senderFont)
                        .lineLimit(expanded ? nil : 1)
                    if collapsible {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(theme.metadataFont)
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    Text(verbatim: message.timestamp)
                        .font(theme.metadataFont)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Text(verbatim: expanded ? message.address : snippet)
                    .font(theme.metadataFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 15)
    }

    private var initials: String {
        message.sender.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    private var snippet: String {
        switch message.body {
        case .plain(let text):
            text.prefix(180).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .html:
            message.address
        }
    }
}
