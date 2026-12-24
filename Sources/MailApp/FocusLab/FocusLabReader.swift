import MailCore
import SwiftUI

struct FocusLabReader: View {
    let account: FocusLabAccount
    @State private var ruleMessage: FocusMessage?
    @Environment(\.mailTheme) private var theme

    var body: some View {
        if let conversation = account.selected {
            VStack(spacing: 0) {
                controls(conversation)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        message(conversation.match)
                        if conversation.match.reason == .fallback && account.paused {
                            Button("Keep in Focus") {
                                account.run(.change(.setFocus(conversation.match.id, true)))
                            }
                            .disabled(account.busy)
                            .help("Keep this message in Focus and teach the sample sorter to include similar mail.")
                        }
                        context(conversation)
                        FocusDecision(item: conversation.match)
                    }
                    .frame(maxWidth: theme.readerWidth, alignment: .leading)
                    .padding(theme.readerInset)
                    .frame(maxWidth: .infinity)
                }
                .id(conversation.match.id)
            }
            .background(.background)
            .sheet(item: $ruleMessage) { message in
                FocusRuleEditor(account: account, message: message)
            }
        } else if account.folder == .focus && !account.busy {
            ContentUnavailableView("\(account.space.rawValue) Focus is clear", systemImage: "checkmark.circle")
        } else {
            ContentUnavailableView("No messages", systemImage: account.folder.symbol)
        }
    }

    private func controls(_ conversation: FocusConversation) -> some View {
        let item = conversation.match
        let reviewing = account.folder == .review
        let toggle = item.inFocus ? "Remove from Focus" : "Add to Focus"
        return HStack(spacing: 10) {
            Button("Settle", systemImage: "checkmark.circle") {
                account.run(.change(conversation.settle))
            }
            .disabled(conversation.items.allSatisfy { $0.pending || $0.reason == .settled })
            .help("Finish this conversation without changing how similar mail is sorted.")
            Divider().frame(height: 16)
            Button(reviewing ? "Keep in Focus" : toggle, systemImage: "scope") {
                account.run(.change(.setFocus(item.id, reviewing || !item.inFocus)))
            }
            .help("Correct this message and teach the sample sorter how to handle similar mail.")
            Spacer(minLength: 0)
            Button("Always…", systemImage: "slider.horizontal.3") {
                ruleMessage = item.message
            }
            .help("Make a rule for future messages from this sender.")
        }
        .disabled(account.busy)
        .padding(.horizontal, theme.rowInset)
        .frame(height: theme.toolbarHeight)
    }

    private func message(_ item: FocusItem) -> some View {
        let message = item.message
        return VStack(alignment: .leading, spacing: 16) {
            Text(message.subject)
                .font(theme.subjectFont)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(message.sender).font(theme.senderFont)
                    Text(message.address).font(theme.metadataFont).foregroundStyle(.secondary)
                }
                Spacer()
                Text(FocusSample.timestamp(message)).font(theme.metadataFont).foregroundStyle(.secondary)
            }
            HStack {
                Label(item.inFocus ? "In Focus" : "Outside Focus", systemImage: item.inFocus ? "scope" : "tray.full")
                    .font(theme.metadataFont)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker(
                    "Category",
                    selection: Binding(
                        get: { item.category },
                        set: { account.run(.change(.setCategory(item.id, $0))) }
                    )
                ) {
                    Text("Uncategorized").tag(String?.none)
                    ForEach(account.inbox.categories, id: \.self) { name in
                        Text(name).tag(Optional(name))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 220)
                .disabled(account.busy)
                .help("Change this message’s category without moving it in or out of Focus.")
            }
            Divider()
            Text(message.text)
                .font(theme.messageFont)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func context(_ conversation: FocusConversation) -> some View {
        if conversation.items.count > 1 {
            Divider()
            Text("In this conversation").font(.headline)
            if !conversation.match.inFocus && conversation.inFocus {
                Text("Another message keeps this conversation in Focus.")
                    .font(theme.metadataFont).foregroundStyle(.secondary)
            }
            ForEach(conversation.items) { item in
                if item.id != conversation.match.id {
                    DisclosureGroup {
                        Text(item.message.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.message.subject).font(theme.listSubjectFont)
                            let placement = item.inFocus ? "In Focus" : "Outside Focus"
                            let category = item.category ?? "Uncategorized"
                            Text("\(item.message.sender) · \(category) · \(placement)")
                                .font(theme.metadataFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct FocusDecision: View {
    let item: FocusItem
    @Environment(\.mailTheme) private var theme
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            DisclosureGroup("Decision details", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(reason).fixedSize(horizontal: false, vertical: true)
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                        detail("Message type", item.message.kind ?? "Unknown")
                        if let category = item.learnedCategory {
                            detail("Learned category", category)
                        }
                        if let score = item.importance, item.learnedFocus == nil {
                            detail("Sample score", score.formatted(.number.precision(.fractionLength(2))))
                        }
                        if let elapsed = item.elapsedMS { detail("Last sort", "\(elapsed) ms") }
                        if let failure = item.failure { detail("Sorter error", failure.rawValue) }
                    }
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                .font(theme.metadataFont)
                .padding(.top, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.headline)
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
            Text(value)
        }
    }

    private var reason: String {
        if item.reason == .model, let included = item.learnedFocus, let kind = item.message.kind {
            let decision = included ? "include" : "skip"
            return "Your correction taught the sorter to \(decision) “\(kind)” from \(item.message.address)."
        }
        return switch item.reason {
        case .pending: "Sorting this message…"
        case .model:
            item.inFocus
                ? "The sample sorter marked this message as important."
                : "The sample sorter gave this message a low importance score."
        case .uncertain: "The sample sorter wasn’t sure, so this message stays in Focus."
        case .rule: "A rule for this sender determined whether the message belongs in Focus."
        case .manual: "You corrected how this message appears in Focus."
        case .fallback:
            item.failure == nil
                ? "This message stays in Focus until you move it."
                : "Sorting was unavailable. This message stayed visible in Focus."
        case .reminder: "A reminder brought this message back to Focus."
        case .settled: "You settled this conversation. This doesn’t teach the sorter a preference."
        }
    }
}
