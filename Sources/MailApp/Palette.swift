import SwiftUI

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
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(workspace.results.enumerated()), id: \.element) { index, command in
                                commandButton(command, index: index).id(index)
                            }
                            if workspace.results.isEmpty {
                                Text("No matching commands")
                                    .foregroundStyle(.secondary)
                                    .padding(18)
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: min(316, CGFloat(max(1, workspace.results.count)) * 38 + 12))
                    .onChange(of: workspace.highlight) { _, index in reader.scrollTo(index) }
                    .onChange(of: workspace.query) { _, _ in reader.scrollTo(0) }
                    .onChange(of: workspace.step) { _, _ in
                        reader.scrollTo(0)
                        searching = true
                    }
                }
            }
            .frame(width: 470)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
            .padding(.top, 100)
        }
        .onAppear { searching = true }
    }

    private func commandButton(_ command: MailCommand, index: Int) -> some View {
        let selected = workspace.highlight == index
        return Button {
            workspace.run(command)
        } label: {
            HStack {
                Image(systemName: command.symbol)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(workspace.title(for: command)).lineLimit(1)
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
