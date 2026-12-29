import MailCore
import SwiftUI

struct ThreadReader: View {
    let thread: MailThread
    let reading: Bool
    let replying: Bool
    var workspace: Workspace?
    var asks = 0
    var onSubjectHeight: ((CGFloat) -> Void)?
    @State private var history = ThreadHistory()
    @State private var position = ReadingPosition()
    @Environment(\.mailTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollViewReader { proxy in
            ReaderScrollView(reading: reading, workspace: workspace) {
                VStack(alignment: .leading, spacing: 0) {
                    subject
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { onSubjectHeight?($0) }
                    EarlierMessages(
                        thread: thread, workspace: workspace,
                        history: Binding {
                            history
                        } set: { changed in
                            history = changed
                            position.messagesToggled()
                        })
                    VStack(alignment: .leading, spacing: 0) {
                        ReaderHeader(workspace: workspace, thread: thread, message: thread.latest, expanded: true)
                    }
                    .id(Self.latestHeader)
                    MessageBodyView(message: thread.latest, workspace: workspace)
                        .id(thread.latest.id)
                }
            }
            .environment(\.readingPosition, position)
            .onChange(of: replying, initial: true) { _, replying in position.replying = replying }
            .onChange(of: conversation, initial: true) { _, conversation in recordPlaces(in: conversation) }
            .onAppear { reopen(with: proxy) }
            .onChange(of: reading) { position.holdThroughReflow(measuringHistory: true) }
            .onChange(of: colorScheme) { position.holdThroughReflow() }
            .onChange(of: focusTarget) { showFocusTarget(with: proxy) }
            .onChange(of: asks) {
                guard let workspace else { return }
                let message = workspace.session.mail.focusRow(for: thread).message.id
                let latest = message == thread.latest.id
                if !latest { history.reveal(message) }
                position.forget()
                proxy.scrollTo(latest ? AnyHashable(Self.latestHeader) : AnyHashable(message), anchor: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.background)
        }
    }

    private static let latestHeader = "latest-header"

    private var conversation: ReadingPlaces.Conversation {
        ReadingPlaces.Conversation(thread: thread.id, latest: thread.latest.id, focusTarget: focusTarget)
    }

    private func recordPlaces(in conversation: ReadingPlaces.Conversation) {
        position.onMove = { [weak session = workspace?.session, history = $history] place in
            session?.readingPlaces.save(
                .init(conversation: conversation, place: place, history: history.wrappedValue))
        }
    }

    private func reopen(with proxy: ScrollViewProxy) {
        position.bringIntoView = { proxy.scrollTo($0, anchor: .center) }
        position.measureRows = { [history = $history, thread] message in
            guard !history.wrappedValue.hasExpandedHTML(in: thread) else { return }
            history.wrappedValue.measure(upTo: message, in: thread)
        }
        guard let saved = workspace?.session.readingPlaces.reopen(conversation, replying: replying) else {
            return showFocusTarget(with: proxy)
        }
        history = saved.history.returning(to: saved.place.message, in: thread)
        position.hold(saved.place)
    }

    private func showFocusTarget(with proxy: ScrollViewProxy) {
        guard let focusTarget else { return }
        history.reveal(focusTarget)
        guard !replying else { return }
        position.forget()
        Task { proxy.scrollTo(focusTarget, anchor: .top) }
    }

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
}

struct ReaderScrollView<Content: View>: View {
    let reading: Bool
    let workspace: Workspace?
    @ViewBuilder let content: Content
    @State private var scrollBarWidth: CGFloat = 0
    @Environment(\.mailTheme) private var theme

    var body: some View {
        GeometryReader { pane in
            let columnWidth = min(theme.readerWidth, max(0, pane.size.width - 2 * theme.readerInset))
            let gutter = (pane.size.width - columnWidth) / 2
            ScrollView {
                content
                    .environment(\.pageSideMargin, min(theme.pageMargin, max(0, gutter - scrollBarWidth - 1)))
                    .frame(width: columnWidth, alignment: .leading)
                    .padding(.leading, gutter)
                    .padding(.vertical, theme.readerInset - FocusRing.clearance)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        ReadingFocus(reading: reading, workspace: workspace, scrollBarWidth: $scrollBarWidth)
                    }
            }
        }
        .padding(.vertical, FocusRing.clearance)
    }
}

struct ThreadHistory {
    private static let longestArrival = 6
    private static let mostMeasured = 20
    private(set) var arrives = false
    private var showingPreviews: Bool?
    private var expanded: Set<MailMessage.ID> = []
    private(set) var measured = 0..<0

    func showsPreviews(count: Int) -> Bool {
        count == 1 || (showingPreviews ?? (count == 2))
    }

    func allExpanded(_ messages: ArraySlice<MailMessage>) -> Bool {
        showsPreviews(count: messages.count) && messages.allSatisfy { expanded.contains($0.id) }
    }

    func isExpanded(_ id: MailMessage.ID) -> Bool {
        expanded.contains(id)
    }

    func hasExpandedHTML(in thread: MailThread) -> Bool {
        guard !expanded.isEmpty else { return false }
        return thread.messages.dropLast().contains { message in
            if case .html = message.body { isExpanded(message.id) } else { false }
        }
    }

    mutating func reveal(_ id: MailMessage.ID) {
        arrives = false
        showingPreviews = true
        expanded.insert(id)
    }

    func returning(to id: MailMessage.ID, in thread: MailThread) -> Self {
        var history = self
        history.arrives = false
        history.measure(upTo: id, in: thread)
        return history
    }

    mutating func measure(upTo id: MailMessage.ID, in thread: MailThread) {
        let earlier = thread.messages.dropLast()
        let end = min(earlier.count, earlier.prefix { $0.id != id }.count + 1)
        measured = max(0, end - Self.mostMeasured)..<end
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
                            if let workspace, workspace.jevSettings?.enabledSince != nil {
                                let show = !visible && workspace.hasJevSuggestion(in: thread, includingLatest: false)
                                JevIndicator()
                                    .opacity(show ? 1 : 0)
                                    .accessibilityHidden(!show)
                                    .allowsHitTesting(show)
                            }
                        }
                    } icon: {
                        DisclosureChevron(expanded: visible)
                            .animation(motion.feedback, value: visible)
                    }
                }
                .accessibilityValue(visible ? "Expanded" : "Collapsed")
                .help(visible ? "Hide earlier messages" : "Show earlier messages")
                Spacer()
                Button {
                    history.toggleAll(messages)
                } label: {
                    FixedWidthExpansionTitle(allExpanded: allExpanded)
                }
                .accessibilityLabel(allExpanded ? "Collapse all earlier messages" : "Expand all earlier messages")
            }
            .buttonStyle(TextButtonStyle())
            .padding(.vertical, 2)
            Divider()
        }

        if visible {
            EarlierMessageList(thread: thread, workspace: workspace, history: $history)
        }
    }
}

private struct FixedWidthExpansionTitle: View {
    let allExpanded: Bool

    var body: some View {
        ZStack(alignment: .trailing) {
            Group {
                Text("Expand All")
                Text("Collapse All")
            }
            .hidden()
            .accessibilityHidden(true)
            Text(allExpanded ? "Collapse All" : "Expand All")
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
        let messages = thread.messages.dropLast()
        let measured = history.measured.clamped(to: messages.indices)
        VStack(alignment: .leading, spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 0) {
                rows(messages[..<measured.lowerBound], motion: motion, atRest: atRest)
            }
            rows(messages[measured], motion: motion, atRest: atRest)
            LazyVStack(alignment: .leading, spacing: 0) {
                rows(messages[measured.upperBound...], motion: motion, atRest: atRest)
            }
        }
        .onAppear { arrived = true }
    }

    private func rows(_ messages: ArraySlice<MailMessage>, motion: MailMotion, atRest: Bool) -> some View {
        ForEach(messages) { message in
            let expanded = history.isExpanded(message.id)
            VStack(alignment: .leading, spacing: 0) {
                ReaderHeader(
                    workspace: workspace, thread: thread, message: message, expanded: expanded,
                    arrival: HeaderArrival(animation: motion.disclosure, atRest: atRest)
                ) {
                    withAnimation(motion.disclosure) {
                        history.toggle(message.id)
                    }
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
}

private struct HeaderArrival: ViewModifier {
    var animation: Animation?
    var atRest = true

    func body(content: Content) -> some View {
        content.animation(animation) { header in
            header
                .opacity(atRest ? 1 : 0.2)
                .visualOffset(y: atRest ? 0 : -4)
        }
    }
}

private struct ReaderHeader: View {
    let workspace: Workspace?
    let thread: MailThread
    let message: MailMessage
    let expanded: Bool
    var arrival = HeaderArrival()
    var toggle: (() -> Void)?

    var body: some View {
        let target = MailTarget(thread: thread.id, message: message.id)
        let jev = JevMessageActions(workspace: workspace, target: target)
        let header = MessageHeader(
            message: message, expanded: expanded, collapsible: toggle != nil, jevState: jev?.state
        )
        .modifier(arrival)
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
            PlainMessage(text: text).background { ReadingMark(message: message.id, text: text) }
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
