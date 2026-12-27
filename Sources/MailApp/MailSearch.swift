import MailCore
import SwiftUI

struct MailSearch: View {
    let workspace: Workspace
    @FocusState private var focused: Bool

    private var query: Binding<String> {
        Binding(get: { workspace.session.searchText }, set: { workspace.filter($0) })
    }

    private var recipients: [String] {
        let senders = workspace.senderChoices
        return senders + workspace.session.mail.aliases.filter { !senders.contains($0) }
    }

    var body: some View {
        HStack {
            TextField(
                "Search this section", text: query
            )
            .textFieldStyle(.plain)
            .focused($focused)
            .modifier(
                FieldFocus(
                    workspace: workspace, value: true, trigger: .search(workspace.session.searchRequest),
                    resting: false,
                    focus: $focused)
            )
            .onSubmit { focused = false }
            .onExitCommand { close() }
            Menu("Filter by recipient", systemImage: "line.3.horizontal.decrease.circle") {
                ForEach(recipients, id: \.self) { address in
                    Button(address) { workspace.filter("to:" + address) }
                }
            }
            .menuStyle(.borderlessButton)
            .labelStyle(.iconOnly)
            .fixedSize()
            Button("Close search", systemImage: "xmark.circle.fill") { close() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .padding(12)
    }

    private func close() {
        workspace.filter("")
        workspace.session.searching = false
    }
}
