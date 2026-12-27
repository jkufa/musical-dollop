import MailApp
import SwiftUI

struct NavigationPage: View {
    @Binding var state: PlaygroundState

    var body: some View {
        InteractiveSpecimen(
            title: "Commands",
            detail: "commandSelection marks the command Return will run. It drops a category’s color. "
                + "In Delight, the material blends with the mail behind it.",
            increasedContrast: state.increasedContrast
        ) { offset in
            state.moveCommand(by: offset)
        } controls: {
            Toggle("Filtering (selected command shows ↩)", isOn: $state.filtering)
        } content: { takeFocus in
            VStack(spacing: 2) {
                ForEach(DesignCommand.allCases) { command in
                    DesignCommandRow(
                        command, selected: state.command == command, showsReturn: state.filtering,
                        appearance: state.category
                    ) {
                        state.command = command
                        takeFocus()
                    }
                }
            }
            .padding(6)
            .background(.regularMaterial)
        }
        InteractiveSpecimen(
            title: "Sidebar",
            detail:
                "navigationSelection marks the open mailbox or category. It gains an outline with increased contrast.",
            increasedContrast: state.increasedContrast
        ) { offset in
            state.moveSection(by: offset)
        } controls: {
            EmptyView()
        } content: { takeFocus in
            VStack(spacing: 0) {
                ForEach(DesignSection.allCases) { section in
                    DesignSidebarRow(section, selected: state.section == section, appearance: state.category) {
                        state.section = section
                        takeFocus()
                    }
                }
            }
            .padding(8)
        }
    }
}
