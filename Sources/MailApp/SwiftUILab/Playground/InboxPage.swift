import MailApp
import MailCore
import SwiftUI

struct InboxPage: View {
    @Binding var state: PlaygroundState

    var body: some View {
        InteractiveSpecimen(
            title: "Conversation list",
            detail: "Click a row or press ↑ and ↓. The selected row uses \(selectedRole.name).",
            increasedContrast: state.increasedContrast
        ) { offset in
            state.moveMail(by: offset)
        } controls: {
            Picker("Focus", selection: $state.listFocused) {
                Text("List has focus").tag(true)
                Text("Focus elsewhere").tag(false)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Toggle("Selected conversation is unread", isOn: $state.unread[includes: state.mail])
        } content: { takeFocus in
            VStack(spacing: 0) {
                ForEach(DesignMail.allCases) { mail in
                    Button {
                        state.mail = mail
                        takeFocus()
                    } label: {
                        row(mail, selection: state.selection(of: mail), unread: state.unread.contains(mail))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(state.mail == mail ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        }
        Specimen(
            title: "Row states", detail: "Each role shows an unread conversation above a read one.",
            increasedContrast: state.increasedContrast
        ) {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(RowSelection.allCases, id: \.self, content: states)
            }
            .padding(.vertical, 14)
        }
    }

    private var selectedRole: DesignColorRole {
        state.catalog.inboxRole(state.selection(of: state.mail))
    }

    private func states(_ selection: RowSelection) -> some View {
        let role = state.catalog.inboxRole(selection)
        return VStack(alignment: .leading, spacing: 6) {
            RoleCaption(name: role.name, usage: role.usage).padding(.horizontal, 16)
            VStack(spacing: 0) {
                ForEach([true, false], id: \.self) { unread in
                    row(.conversation, selection: selection, unread: unread)
                        .accessibilityAddTraits(selection == .ordinary ? [] : .isSelected)
                }
            }
        }
    }

    private func row(_ mail: DesignMail, selection: RowSelection, unread: Bool) -> some View {
        DesignInboxRow(mail, density: state.density, selection: selection, unread: unread)
    }
}

struct RoleCaption: View {
    let name: String
    let usage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name).font(.callout.monospaced().weight(.medium))
            Text(verbatim: usage).font(.callout).paneSecondary()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
