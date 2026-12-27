import SwiftUI

struct RuleMenuItems: View {
    let workspace: Workspace

    var body: some View {
        if let offer = workspace.previewedRuleOffer {
            let matches = workspace.matchingRules(for: offer.target)
            if matches.count > 1 {
                Menu("Edit Rule…", systemImage: MailCommand.rule.symbol) {
                    ForEach(matches) { rule in
                        Button {
                            workspace.openRule(offer, editing: rule)
                        } label: {
                            Text(verbatim: rule.title + " · " + rule.effect)
                        }
                    }
                }
            } else {
                Section(matches.first?.title ?? "") {
                    Button(workspace.ruleTitle(for: offer), systemImage: MailCommand.rule.symbol) {
                        workspace.openRule(offer)
                    }
                }
            }
            Divider()
        }
    }
}
