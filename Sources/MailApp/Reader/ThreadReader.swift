import MailCore
import SwiftUI

struct ThreadReader: View {
    let thread: MailThread
    let reading: Bool
    let replying: Bool
    var workspace: Workspace?
    var asks = 0
    @State private var history = ThreadHistory()
    @FocusState private var focused: Bool
    @Environment(\.mailTheme) private var theme

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                column {
                    subject
                    EarlierMessages(thread: thread, workspace: workspace, history: $history)
                    VStack(alignment: .leading, spacing: 0) {
                        ReaderHeader(workspace: workspace, thread: thread, message: thread.latest, expanded: true)
                    }
                    .id(Self.latestHeader)
                    MessageBodyView(message: thread.latest, workspace: workspace)
                        .id(thread.latest.id)
                }
                .padding(.bottom, theme.readerInset)
                .background {
                    ReadingEnd(replying: replying)
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: focusTarget, initial: true) { _, target in
                guard let target else { return }
                history.reveal(target)
                guard !replying else { return }
                Task { proxy.scrollTo(target, anchor: .top) }
            }
            .onChange(of: asks) {
                guard let workspace else { return }
                let message = workspace.session.mail.focusRow(for: thread).message.id
                let latest = message == thread.latest.id
                if !latest { history.reveal(message) }
                proxy.scrollTo(latest ? AnyHashable(Self.latestHeader) : AnyHashable(message), anchor: .top)
            }
            .focused($focused)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.background)
            .onChange(of: reading, initial: true) { _, reading in focused = reading }
        }
    }

    private static let latestHeader = "latest-header"

    var focusTarget: MailMessage.ID? {
        guard let workspace, workspace.mailbox.folder == .inbox else { return nil }
        let row = workspace.session.mail.focusRow(for: thread)
        return row.newerCount > 0 ? row.message.id : nil
    }

    private var subject: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: thread.subject)
                .font(theme.subjectFont)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            if let workspace {
                Spacer(minLength: 8)
                ReaderCategory(workspace: workspace, thread: thread)
                    .layoutPriority(1)
            }
        }
    }

    private func column(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: theme.readerWidth, alignment: .leading)
            .padding(.horizontal, theme.readerInset)
            .padding(.top, theme.readerInset)
            .frame(maxWidth: .infinity)
    }
}

private struct ReadingEnd: NSViewRepresentable {
    let replying: Bool

    func makeNSView(context _: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context _: Context) { view.replying = replying }

    final class Marker: NSView {
        var replying = false
        private var bottom: CGFloat?
        private var offset: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            center.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
            bottom = nil
            guard window != nil, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView
            center.addObserver(self, selector: #selector(track), name: NSView.boundsDidChangeNotification, object: clip)
            center.addObserver(self, selector: #selector(track), name: NSView.frameDidChangeNotification, object: clip)
            center.addObserver(
                self, selector: #selector(track), name: NSView.frameDidChangeNotification, object: document)
            track()
        }

        @objc private func track(_: Notification? = nil) {
            guard let scroll = enclosingScrollView else { return }
            let clip = scroll.contentView
            let previousBottom = bottom
            let previousOffset = offset
            offset = clip.bounds.minY
            let target = clip.documentRect.maxY - clip.bounds.height
            bottom = target

            guard replying, let previousBottom, previousOffset >= previousBottom - 1,
                offset >= previousOffset, target > previousBottom, target > offset
            else { return }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            scroll.reflectScrolledClipView(clip)
        }
    }
}

struct ThreadHistory {
    private static let longestArrival = 6
    private(set) var arrives = false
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

    mutating func reveal(_ id: MailMessage.ID) {
        arrives = false
        showingPreviews = true
        expanded.insert(id)
    }

    mutating func toggle(_ id: MailMessage.ID) {
        expanded.formSymmetricDifference([id])
    }

    mutating func togglePreviews(count: Int) {
        let showing = !showsPreviews(count: count)
        arrives = showing && expanded.isEmpty && count <= Self.longestArrival
        showingPreviews = showing
    }

    mutating func toggleAll(_ messages: ArraySlice<MailMessage>) {
        arrives = false
        expanded = allExpanded(messages) ? [] : Set(messages.map(\.id))
        showingPreviews = true
    }
}

private struct EarlierMessages: View {
    let thread: MailThread
    let workspace: Workspace?
    @Binding var history: ThreadHistory
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let messages = thread.messages.dropLast()
        let motion = theme.motion(reduceMotion: reduceMotion)
        let visible = history.showsPreviews(count: messages.count)
        if messages.count > 1 {
            let allExpanded = history.allExpanded(messages)
            HStack {
                Button {
                    history.togglePreviews(count: messages.count)
                } label: {
                    Label {
                        HStack(spacing: 6) {
                            Text("\(messages.count) earlier messages")
                            if !visible, workspace?.hasJevSuggestion(in: thread, includingLatest: false) == true {
                                JevIndicator()
                            }
                        }
                    } icon: {
                        DisclosureChevron(expanded: visible)
                            .animation(motion.feedback, value: visible)
                    }
                    .frame(minHeight: theme.toolTarget)
                    .contentShape(.rect)
                }
                .accessibilityValue(visible ? "Expanded" : "Collapsed")
                .help(visible ? "Hide earlier messages" : "Show earlier messages")
                Spacer()
                Button {
                    history.toggleAll(messages)
                } label: {
                    Text(allExpanded ? "Collapse All" : "Expand All")
                        .frame(minHeight: theme.toolTarget)
                        .contentShape(.rect)
                }
                .accessibilityLabel(allExpanded ? "Collapse all earlier messages" : "Expand all earlier messages")
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 2)
            Divider()
        }

        if visible {
            EarlierMessageList(thread: thread, workspace: workspace, history: $history)
        }
    }
}

private struct EarlierMessageList: View {
    let thread: MailThread
    let workspace: Workspace?
    @Binding var history: ThreadHistory
    @State private var arrived = false
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let motion = theme.motion(reduceMotion: reduceMotion)
        let atRest = arrived || !history.arrives || motion.disclosure == nil
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(thread.messages.dropLast()) { message in
                let expanded = history.isExpanded(message.id)
                VStack(alignment: .leading, spacing: 0) {
                    ReaderHeader(workspace: workspace, thread: thread, message: message, expanded: expanded) {
                        withAnimation(motion.disclosure) {
                            history.toggle(message.id)
                        }
                    }
                    .animation(motion.disclosure) { header in
                        header
                            .opacity(atRest ? 1 : 0.2)
                            .visualOffset(y: atRest ? 0 : -4)
                    }

                    if expanded {
                        MessageBodyView(message: message, workspace: workspace)
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: -4)), removal: .opacity))
                    }
                    Divider()
                }
                .id(message.id)
            }
        }
        .onAppear { arrived = true }
    }
}

private struct ReaderHeader: View {
    let workspace: Workspace?
    let thread: MailThread
    let message: MailMessage
    let expanded: Bool
    var toggle: (() -> Void)?

    var body: some View {
        let target = MailTarget(thread: thread.id, message: message.id)
        let jev = JevMessageActions(workspace: workspace, target: target)
        let header = MessageHeader(
            message: message, expanded: expanded, collapsible: toggle != nil, jevState: jev?.state
        )
        .contentShape(.rect)
        Group {
            if let toggle {
                Button(action: toggle) { header }
                    .buttonStyle(.plain)
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .help(expanded ? "Collapse message" : "Expand message")
            } else {
                header
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if expanded, let workspace {
                ImageShield(workspace: workspace, message: message).padding(.bottom, 8)
            }
        }
        .contextMenu {
            if let workspace {
                ReaderActions(workspace: workspace, thread: thread, message: message, jev: jev) {
                    if !expanded { toggle?() }
                }
            }
        }
        if expanded, let jev, let workspace {
            JevSuggestionView(actions: jev, appearance: workspace.appearance(for:))
                .id(target)
        }
    }
}

private struct MessageBodyView: View {
    let message: MailMessage
    let workspace: Workspace?
    @Environment(\.readerServices) private var services

    var body: some View {
        content.padding(.bottom, 20)
            .environment(\.readerServices, workspace?.privacy.services(for: message, base: services) ?? services)
    }

    @ViewBuilder private var content: some View {
        switch message.body {
        case .plain(let text):
            PlainMessage(text: text)
        case .html(let markup):
            HTMLMessage(message: message, markup: markup)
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
    let collapsible: Bool
    let jevState: JevState?
    @Environment(\.mailTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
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
                    if !expanded, case .suggested = jevState {
                        JevIndicator()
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
                    .lineLimit(expanded ? 2 : 1)
                    .truncationMode(expanded ? .middle : .tail)
                    .padding(.trailing, expanded ? theme.toolTarget + 4 : 0)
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
            message.bodyText.map { $0.prefix(180).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                ?? message.address
        }
    }
}
