import SwiftUI

struct PaletteOption: Identifiable {
    let id: MailCommand
    let title: String
}

struct Palette: View {
    @Bindable var workspace: Workspace

    var body: some View {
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
                HStack(spacing: 12) {
                    if let step = workspace.step {
                        Button("Back", systemImage: "chevron.left") { workspace.showPalette() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                        Text(workspace.title(for: step)).foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    PaletteSearch(
                        prompt: workspace.step == nil ? "Search commands" : "Filter", step: workspace.step,
                        showing: workspace.palette, text: $workspace.query
                    )
                    .padding(.bottom, 1)
                }
                .padding(16)
                Divider()
                if let preview = workspace.suggestionPreview {
                    suggestionHeader(preview)
                }
                ScrollViewReader { reader in
                    let options = workspace.paletteOptions
                    let index = workspace.highlight
                    let selected = options.indices.contains(index) ? options[index].id : nil
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(options) { option in
                                commandButton(option, selected: selected == option.id)
                            }
                            if workspace.awaitingSuggestion {
                                askingRow
                            } else if options.isEmpty {
                                Text(emptyMessage)
                                    .foregroundStyle(.secondary)
                                    .padding(18)
                            }
                        }
                        .padding(6)
                        .id(VerticalEdge.top)
                    }
                    .frame(height: min(316, CGFloat(max(1, options.count)) * 38 + 12))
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
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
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
        AccessibilityNotification.Announcement(message).post()
    }

    private var askingRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Asking Delight…")
            Spacer()
            Text("Esc closes this menu. The request continues.").font(.callout)
        }
        .lineLimit(1)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .accessibilityElement(children: .combine)
    }

    private var emptyMessage: String {
        if workspace.step == .suggestions && workspace.suggestionPreview == nil {
            return "Suggestions for this email are no longer available."
        }
        return "No matching commands"
    }

    private func suggestionHeader(_ preview: SuggestionPreview) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: preview.sender).fontWeight(.medium)
                Text(verbatim: preview.subject).foregroundStyle(.secondary).layoutPriority(-1)
                Spacer(minLength: 0)
                Text(verbatim: preview.timestamp).foregroundStyle(.secondary).fixedSize()
            }
            .lineLimit(1)
            if let notice = preview.notice {
                Text(verbatim: notice).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if preview.requiresSelection {
                Text("Select an action with ↑ or ↓, then press Return.").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func commandButton(_ option: PaletteOption, selected: Bool) -> some View {
        let command = option.id
        return CommandRow(
            command: command, title: option.title, selected: selected,
            showsReturn: selected && (!workspace.query.isEmpty || workspace.step == .suggestions),
            appearance: workspace.appearance(for:)
        ) {
            if case .suggestion = command, JevMessageActions.isRepeatedClick() { return }
            workspace.run(command)
        }
    }
}

private struct PaletteSearch: NSViewRepresentable {
    let prompt: String
    let step: MailCommand?
    let showing: Bool
    @Binding var text: String

    func makeNSView(context _: Context) -> PaletteField { PaletteField(step: step) }

    func updateNSView(_ field: PaletteField, context: Context) {
        field.edited = { text = $0 }
        field.placeholderString = prompt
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
    let appearance: (String) -> CategoryAppearance
    let action: () -> Void
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let colors = theme.colors.commandSelection
        Button(action: action) {
            HStack {
                switch command {
                case .category(let name), .categorize(.some(let name)):
                    categoryLabel(name).lineLimit(1)
                default:
                    Image(systemName: command.symbol)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    if case .suggestion(.categorize(let name), _) = command {
                        Text("Categorize as \(categoryLabel(name).text)").lineLimit(1)
                    } else {
                        Text(title).lineLimit(1)
                    }
                }
                Spacer()
                Text(showsReturn ? "↩" : command.paletteHint)
                    .foregroundStyle(
                        selected ? AnyShapeStyle(colors.detail) : AnyShapeStyle(theme.colors.secondaryText))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(colors.fill).strokeBorder(colors.outline)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func categoryLabel(_ name: String) -> CategoryLabel {
        CategoryLabel(name: name, appearance: appearance(name), highlighted: selected)
    }
}
