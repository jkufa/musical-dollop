import SwiftUI

struct PaletteOption: Identifiable {
    let id: MailCommand
    let title: String
}

struct Palette: View {
    @Bindable var workspace: Workspace
    @FocusState private var searching: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Button {
                workspace.togglePalette()
            } label: {
                Rectangle().fill(.black.opacity(0.16))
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
                    TextField(workspace.step == nil ? "Search commands" : "Filter", text: $workspace.query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($searching)
                }
                .padding(16)
                Divider()
                ScrollViewReader { reader in
                    let options = workspace.paletteOptions
                    let index = workspace.highlight
                    let selected = options.indices.contains(index) ? options[index].id : nil
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(options) { option in
                                commandButton(option, selected: selected == option.id)
                            }
                            if options.isEmpty {
                                Text("No matching commands")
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
                        reader.scrollTo(VerticalEdge.top, anchor: .top)
                        searching = true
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
        .onAppear { searching = true }
    }

    private func commandButton(_ option: PaletteOption, selected: Bool) -> some View {
        let command = option.id
        return Button {
            workspace.run(command)
        } label: {
            HStack {
                Image(systemName: command.symbol)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(option.title).lineLimit(1)
                Spacer()
                Text(selected && !workspace.query.isEmpty ? "↩" : command.paletteHint)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(.tint.opacity(0.17))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
