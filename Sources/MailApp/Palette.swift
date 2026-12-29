import SwiftUI

struct PaletteOption: Identifiable {
    let id: MailCommand
    let title: String
}

struct Palette: View {
    @Bindable var workspace: Workspace
    @State private var spokenStep: MailCommand?
    @State private var spoken: PaletteSpeech?
    @Environment(\.announcer) private var announce
    @Environment(\.mailTheme) private var theme

    init(workspace: Workspace) {
        self.workspace = workspace
        _spokenStep = State(initialValue: workspace.step)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        ZStack(alignment: .top) {
            Button {
                if workspace.step == .suggestions, JevMessageActions.isRepeatedClick() { return }
                workspace.togglePalette()
            } label: {
                Color.clear
                    .contentShape(.rect)
                    .background {
                        Rectangle().fill(.black.opacity(0.16))
                            .modifier(FloatingArrival(surface: .scrim))
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close commands")
            VStack(spacing: 0) {
                let options = workspace.paletteOptions
                header
                Divider()
                if let preview = workspace.suggestionPreview {
                    suggestionHeader(preview, hasMatches: !options.isEmpty)
                }
                ScrollViewReader { reader in
                    let index = workspace.highlight
                    let highlighted = options.indices.contains(index) ? options[index] : nil
                    let selected = highlighted?.id
                    let current = workspace.currentChoice
                    ZStack {
                        if options.isEmpty {
                            PaletteMessage(text: emptyMessage, waiting: workspace.awaitingSuggestion)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    ForEach(options) { option in
                                        commandButton(
                                            option, selected: selected == option.id, current: current == option.id)
                                    }
                                }
                                .padding(PaletteLayout.listInset)
                                .id(VerticalEdge.top)
                            }
                            .frame(height: min(316, PaletteLayout.listHeight(rows: options.count)))
                        }
                    }
                    .task(id: speech(for: highlighted, isCurrent: selected != nil && current == selected)) {
                        await speak(speech(for: highlighted, isCurrent: selected != nil && current == selected))
                    }
                    .onChange(of: selected) { _, command in
                        if let command { reader.scrollTo(command) }
                    }
                    .onChange(of: workspace.query) { _, _ in
                        reader.scrollTo(VerticalEdge.top, anchor: .top)
                    }
                    .onChange(of: workspace.step) { _, _ in
                        guard workspace.palette else { return }
                        reader.scrollTo(VerticalEdge.top, anchor: .top)
                    }
                }
            }
            .frame(width: 470)
            .clipShape(shape.inset(by: 1))
            .background { FloatingSurface(shape: shape) }
            .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
            .modifier(FloatingArrival(surface: .palette))
            .padding(.top, 100)
        }
        .onChange(of: workspace.suggestionSession, initial: true) { announceSuggestions() }
        .onChange(of: workspace.suggestionPreview == nil) { _, unavailable in
            if unavailable { announceSuggestions() }
        }
    }

    private func announceSuggestions() {
        guard workspace.step == .suggestions else { return }
        let message = workspace.suggestionPreview.map { $0.announcement ?? "" } ?? emptyMessage
        guard !message.isEmpty else { return }
        spokenStep = .suggestions
        announce(message)
    }

    private func speech(for option: PaletteOption?, isCurrent: Bool) -> PaletteSpeech? {
        guard workspace.palette else { return nil }
        if let option {
            let name = option.title.withoutEllipsis
            return PaletteSpeech(
                step: workspace.step, command: option.id, message: isCurrent ? name + ", current category" : name)
        }
        let unavailable = workspace.step == .suggestions && workspace.suggestionPreview == nil
        guard workspace.results.isEmpty, !workspace.awaitingSuggestion, !unavailable else { return nil }
        return PaletteSpeech(step: workspace.step, command: nil, message: emptyMessage)
    }

    private func speak(_ speech: PaletteSpeech?) async {
        guard let speech else {
            spoken = nil
            return
        }
        do { try await Task.sleep(for: PaletteSpeech.pause) } catch { return }
        guard speech != spoken else { return }
        let arrived = spokenStep != speech.step
        spoken = speech
        spokenStep = speech.step
        announce(arrived ? stepTitle + ". " + speech.message : speech.message)
    }

    private var stepTitle: String { workspace.step.map { workspace.title(for: $0).withoutEllipsis } ?? "Commands" }

    private var header: some View {
        HStack(spacing: PaletteLayout.iconGap) {
            if workspace.step == nil {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.colors.secondaryText)
                    .frame(width: PaletteLayout.iconColumn)
                    .accessibilityHidden(true)
            } else {
                Button("Back", systemImage: "chevron.left") { workspace.showPalette() }
                    .buttonStyle(ToolbarIconStyle())
                    .help("Back to commands")
                    .padding(.horizontal, (PaletteLayout.iconColumn - theme.toolTarget) / 2)
                Text(stepTitle)
                    .font(.title3.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Divider().frame(height: 16)
            }
            PaletteSearch(
                prompt: workspace.step == nil ? "Search commands" : "Filter", name: searchName, step: workspace.step,
                showing: workspace.palette, text: $workspace.query
            )
            .padding(.bottom, 1)
        }
        .padding(.horizontal, PaletteLayout.listInset + PaletteLayout.rowInset)
        .frame(height: PaletteLayout.headerHeight)
    }

    private var searchName: String {
        switch workspace.step {
        case nil: "Search commands"
        case .move: "Filter categories"
        case .jump: "Filter sections"
        case .undoSend: "Filter messages to undo"
        case .suggestions: "Filter suggestions"
        case .snooze: "Filter snooze times"
        case .followUp: "Filter reminder times"
        case .schedule: "Filter send times"
        default: "Filter"
        }
    }

    private var emptyMessage: String {
        if workspace.step == .suggestions {
            guard let preview = workspace.suggestionPreview else {
                return "Suggestions for this email are no longer available."
            }
            if !preview.actions.isEmpty { return "No matches. Clear the filter to see all actions." }
        }
        return workspace.step == nil ? "No matching commands" : "No matches"
    }

    private func suggestionHeader(_ preview: SuggestionPreview, hasMatches: Bool) -> some View {
        let detail = theme.colors.floating.detail
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: preview.sender).fontWeight(.medium)
                Text(verbatim: preview.subject).foregroundStyle(detail).layoutPriority(-1)
                Spacer(minLength: 0)
                Text(verbatim: preview.timestamp).foregroundStyle(detail).fixedSize()
            }
            .lineLimit(1)
            if let notice = preview.notice {
                Text(verbatim: notice).foregroundStyle(detail).fixedSize(horizontal: false, vertical: true)
            }
            if preview.requiresSelection && hasMatches {
                Text("Select an action with ↑ or ↓, then press Return.").foregroundStyle(detail)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func commandButton(_ option: PaletteOption, selected: Bool, current: Bool) -> some View {
        let command = option.id
        return CommandRow(
            command: command, title: option.title, selected: selected,
            showsReturn: selected && (!workspace.query.isEmpty || workspace.step == .suggestions),
            current: current, appearance: workspace.appearance(for:)
        ) {
            if case .suggestion = command, JevMessageActions.isRepeatedClick() { return }
            workspace.run(command)
        }
    }
}

private enum PaletteLayout {
    static let listInset: CGFloat = 6
    static let rowInset: CGFloat = 12
    static let iconColumn: CGFloat = 20
    static let iconGap: CGFloat = 8
    static let headerHeight: CGFloat = 52

    static func listHeight(rows: Int) -> CGFloat { CGFloat(rows) * 38 + 12 }
}

struct PaletteMessage: View {
    let text: String
    var waiting = false
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Group {
            if waiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Asking Delight…").fixedSize()
                    Spacer(minLength: 0)
                    Text("Esc closes this menu. The request continues.")
                        .font(.callout)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            } else {
                Text(text)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(theme.colors.floating.detail)
        .padding(.horizontal, PaletteLayout.listInset + PaletteLayout.rowInset)
        .padding(.vertical, 16)
        .frame(minHeight: PaletteLayout.listHeight(rows: 1))
    }
}

private struct PaletteSpeech: Equatable {
    static let pause = Duration.milliseconds(250)

    let step: MailCommand?
    let command: MailCommand?
    let message: String
}

extension String {
    fileprivate var withoutEllipsis: String { hasSuffix("…") ? String(dropLast()) : self }
}

private struct PaletteSearch: NSViewRepresentable {
    let prompt: String
    let name: String
    let step: MailCommand?
    let showing: Bool
    @Binding var text: String

    func makeNSView(context _: Context) -> PaletteField { PaletteField(step: step) }

    func updateNSView(_ field: PaletteField, context: Context) {
        field.edited = { text = $0 }
        field.placeholderString = prompt
        field.setAccessibilityLabel(name)
        field.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        let stepped = field.step != step
        field.step = step
        if (stepped || !field.composing) && field.stringValue != text { field.stringValue = text }
        if stepped && showing { field.takeFocus() }
    }
}

final class PaletteField: NSTextField {
    fileprivate var step: MailCommand?
    fileprivate var edited: ((String) -> Void)?
    private var arriving = true
    fileprivate var composing: Bool { (currentEditor() as? NSTextView)?.hasMarkedText() == true }

    init(step: MailCommand?) {
        self.step = step
        super.init(frame: .zero)
        font = .preferredFont(forTextStyle: .title3)
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        cell?.isScrollable = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeFocus()
    }

    override func layout() {
        super.layout()
        guard arriving else { return }
        arriving = false
        takeFocus()
    }

    fileprivate func takeFocus() {
        if currentEditor() == nil { window?.makeFirstResponder(self) }
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        if !composing { edited?(stringValue) }
    }
}

struct CommandRow: View {
    let command: MailCommand
    let title: String
    let selected: Bool
    var showsReturn = false
    var current = false
    let appearance: (String) -> CategoryAppearance
    let action: () -> Void
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: PaletteLayout.iconGap) {
                icon.frame(width: PaletteLayout.iconColumn)
                name.lineLimit(1)
                Spacer(minLength: 0)
                Text(showsReturn ? "↩" : command.paletteHint)
                    .foregroundStyle(
                        selected ? theme.colors.commandSelection.detail : theme.colors.floating.detail)
                if current {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(CommandRowStyle(selected: selected))
        .accessibilityValue(current ? "Current category" : "", isEnabled: current)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var category: String? {
        switch command {
        case .category(let name), .categorize(.some(let name)): name
        default: nil
        }
    }

    @ViewBuilder private var icon: some View {
        if let category {
            Text(verbatim: appearance(category).emoji).fixedSize().accessibilityHidden(true)
        } else {
            Image(systemName: command.symbol).accessibilityHidden(true)
        }
    }

    private var name: Text {
        if let category {
            let name = Text(verbatim: category)
            return selected ? name : name.foregroundStyle(appearance(category).color.label)
        }
        if case .suggestion(.categorize(let name), _) = command {
            let label = CategoryLabel(name: name, appearance: appearance(name), highlighted: selected)
            return Text("Categorize as \(label.text)")
        }
        return Text(title)
    }
}

private struct CommandRowStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        CommandRowSurface(label: configuration.label, selected: selected, pressed: configuration.isPressed)
    }
}

struct CommandRowSurface<Content: View>: View {
    let label: Content
    let selected: Bool
    let pressed: Bool
    @State private var hovering: Bool
    @Environment(\.mailTheme) private var theme

    init(label: Content, selected: Bool, pressed: Bool, hovering: Bool = false) {
        self.label = label
        self.selected = selected
        self.pressed = pressed
        _hovering = State(initialValue: hovering)
    }

    private var feedback: ContrastStyle {
        if pressed { return theme.colors.floating.pressed }
        return hovering && !selected ? theme.colors.floating.hover : .clear
    }

    var body: some View {
        let colors = theme.colors.commandSelection
        let shape = RoundedRectangle(cornerRadius: 7)
        label
            .padding(.horizontal, PaletteLayout.rowInset)
            .frame(height: 36)
            .background {
                if selected { shape.fill(colors.fill).strokeBorder(colors.outline) }
                shape.fill(feedback)
            }
            .contentShape(.rect)
            .contentShape(.focusEffect, shape)
            .onHover { hovering = $0 }
    }
}
