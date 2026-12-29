import SwiftUI

struct ImagePreferences: View {
    let workspace: Workspace
    @State private var confirming = false
    @State private var includesExisting = false
    @State private var change: Task<Void, Never>?

    private var privacy: MailPrivacy { workspace.privacy }

    private func accountLabel(_ label: String) -> Text {
        guard let provider = workspace.connection?.identity.provider else { return Text(verbatim: label) }
        return Text("\(label) for \(provider.rawValue)")
    }

    var body: some View {
        @Bindable var privacy = privacy
        VStack(alignment: .leading, spacing: 10) {
            Picker("Remote images", selection: selection) {
                Text("Ask Each Time").tag(ImageMode.ask)
                Text("Never Load").tag(ImageMode.never)
                if privacy.offersBackground {
                    Text("Load Privately").tag(ImageMode.background)
                } else if privacy.mode == .background {
                    Text("Saved Images Only").tag(ImageMode.background)
                }
            }
            .accessibilityLabel(accountLabel("Remote images"))
            .fixedSize()
            .disabled(privacy.changing)
            if confirming {
                consent
            } else {
                Text(explanation).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if privacy.changing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Updating images…")
                }
            }
            if let problem = privacy.problem {
                ProblemLabel(problem).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Remove tracking from links you open", isOn: $privacy.cleansLinks)
                .accessibilityLabel(accountLabel("Remove tracking from links you open"))
        }
    }

    private var selection: Binding<ImageMode> {
        Binding(
            get: { confirming ? .background : privacy.mode },
            set: { mode in
                confirming = mode == .background && privacy.mode != .background
                if !confirming { choose(mode) }
            })
    }

    private func choose(_ mode: ImageMode, includingExisting: Bool = false) {
        change = Task { await workspace.chooseImages(mode, includingExisting: includingExisting) }
    }

    private var explanation: String {
        switch privacy.mode {
        case .ask where !privacy.offersDirect: "This preview can’t load images directly, so they stay blocked."
        case .ask: "Images load only when you click, directly from the sender. Known trackers are always blocked."
        case .never: "Delight never requests remote images. Pictures inside the message still appear."
        case .background where !privacy.offersBackground:
            "This version of Delight has no relay, so it requests nothing. Images it already saved still appear."
        case .background:
            "Images are requested through a relay after mail arrives and saved, encrypted, on this Mac."
                + " If a request fails after it’s sent, Delight doesn’t request that image again for that message."
        }
    }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(
                "Delight will ask a relay for images after mail arrives, whether or not you open it. The sender’s"
                    + " servers see the relay service’s address instead of yours, and can’t tell when you read."
                    + " They can still learn that the message was delivered."
            )
            .fixedSize(horizontal: false, vertical: true)
            if let note = privacy.relayNote {
                Text(note).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Include mail already on this Mac", isOn: $includesExisting)
                .accessibilityLabel(accountLabel("Include mail already on this Mac"))
            HStack {
                Button("Turn On") {
                    confirming = false
                    choose(.background, includingExisting: includesExisting)
                }
                .accessibilityLabel(accountLabel("Turn on private image loading"))
                Button("Cancel") { confirming = false }
                    .accessibilityLabel(accountLabel("Cancel private image loading"))
            }
        }
        .font(.callout)
    }
}
