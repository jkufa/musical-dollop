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
                        EarlierMessages(messages: thread.messages.dropLast())
                        MessageHeader(message: thread.latest, expanded: true)
                        MessageBodyView(message: thread.latest)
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

struct ThreadHistory {
    private var showingPreviews: Bool?
    private var expanded: Set<MailMessage.ID> = []

    func showsPreviews(count: Int) -> Bool {
        count == 1 || (showingPreviews ?? (count == 2))
    }

    func allExpanded(_ messages: ArraySlice<MailMessage>) -> Bool {
        showsPreviews(count: messages.count) && messages.allSatisfy { expanded.contains($0.id) }
    }

    func isExpanded(_ id: MailMessage.ID) -> Bool {
        expanded.contains(id)
    }

    mutating func toggle(_ id: MailMessage.ID) {
        expanded.formSymmetricDifference([id])
    }

    mutating func togglePreviews(count: Int) {
        showingPreviews = !showsPreviews(count: count)
    }

    mutating func toggleAll(_ messages: ArraySlice<MailMessage>) {
        expanded = allExpanded(messages) ? [] : Set(messages.map(\.id))
        showingPreviews = true
    }
}

private struct EarlierMessages: View {
    let messages: ArraySlice<MailMessage>
    @State private var history = ThreadHistory()
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let motion = theme.motion(reduceMotion: reduceMotion)
        let visible = history.showsPreviews(count: messages.count)
        if messages.count > 1 {
            let allExpanded = history.allExpanded(messages)
            HStack {
                Button {
                    history.togglePreviews(count: messages.count)
                } label: {
                    Label {
                        Text("\(messages.count) earlier messages")
                    } icon: {
                        DisclosureChevron(expanded: visible)
                            .animation(motion.feedback, value: visible)
                    }
                }
                .accessibilityValue(visible ? "Expanded" : "Collapsed")
                .help(visible ? "Hide earlier messages" : "Show earlier messages")
                Spacer()
                Button(allExpanded ? "Collapse All" : "Expand All") {
                    history.toggleAll(messages)
                }
                .accessibilityLabel(allExpanded ? "Collapse all earlier messages" : "Expand all earlier messages")
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 8)
            Divider()
        }

        if visible {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(messages) { message in
                    let expanded = history.isExpanded(message.id)
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            withAnimation(motion.disclosure) {
                                history.toggle(message.id)
                            }
                        } label: {
                            MessageHeader(message: message, expanded: expanded, collapsible: true)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                        .help(expanded ? "Collapse message" : "Expand message")

                        if expanded {
                            MessageBodyView(message: message)
                                .transition(
                                    .asymmetric(
                                        insertion: .opacity.combined(with: .offset(y: -4)), removal: .opacity))
                        }
                        Divider()
                    }
                }
            }
        }
    }
}

private struct MessageBodyView: View {
    let message: MailMessage
    @Environment(\.mailTheme) private var theme

    var body: some View {
        content.padding(.bottom, 20)
    }

    @ViewBuilder private var content: some View {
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

private struct DisclosureChevron: View {
    let expanded: Bool
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Image(systemName: "chevron.forward")
            .rotationEffect(.degrees(expanded ? (direction == .rightToLeft ? -90 : 90) : 0))
            .accessibilityHidden(true)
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
                        DisclosureChevron(expanded: expanded)
                            .font(theme.metadataFont)
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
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
