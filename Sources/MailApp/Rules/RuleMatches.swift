import MailCore
import SwiftUI

struct RuleMatches: View {
    let draft: RuleDraft
    let preview: RulePreview?
    let mail: AccountMail
    let composing: Bool
    @Binding var appliesToExisting: Bool
    @State private var showAll = false

    var body: some View {
        if let preview {
            let impact = RuleImpact(preview, mail: mail, draft: draft)
            Section("Mail already here") {
                if impact.samples.isEmpty {
                    Text("No matching mail yet.").foregroundStyle(.secondary)
                }
                if impact.samples.count > 5 {
                    ScrollableCheckbox(title: "Show all \(impact.samples.count) emails", isOn: $showAll).fixedSize()
                }
                ForEach(impact.samples.prefix(showAll ? impact.samples.count : 5)) { row($0) }
                if preview.affectedConversations > 0 {
                    Toggle(isOn: $appliesToExisting) {
                        Text("Also apply to this mail")
                        Text(verbatim: impact.summary)
                    }
                    .toggleStyle(.switch)
                    .disabled(composing)
                    Text(
                        composing
                            ? "Finish or fold your draft to change mail already here."
                            : "Manual choices are preserved. Settled and snoozed mail stays out of Focus."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func row(_ sample: RuleImpact.Sample) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: sample.matched ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(sample.matched ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: sample.subject.isEmpty ? "No subject" : sample.subject).lineLimit(1)
                Text(verbatim: sample.sender).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if let effect = sample.effect {
                    Text(verbatim: effect).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(verbatim: sample.timestamp).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(sample.matched ? "Matches" : "Doesn’t match")
    }
}

private struct ScrollableCheckbox: NSViewRepresentable {
    let title: String
    @Binding var isOn: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isOn: $isOn) }

    func makeNSView(context: Context) -> NSButton {
        NSButton(checkboxWithTitle: title, target: context.coordinator, action: #selector(Coordinator.change))
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.isOn = $isOn
        button.title = title
        button.state = isOn ? .on : .off
    }

    final class Coordinator: NSObject {
        var isOn: Binding<Bool>

        init(isOn: Binding<Bool>) { self.isOn = isOn }

        @objc func change(_ button: NSButton) { isOn.wrappedValue = button.state == .on }
    }
}
