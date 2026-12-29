import MailCore
import SwiftUI

struct ImageShield: View {
    let workspace: Workspace
    let message: MailMessage
    @State private var notice: ImageNotice?
    @State private var presented = false
    @Environment(\.mailTheme) private var theme

    var body: some View {
        ZStack {
            if let notice {
                Button {
                    presented = true
                } label: {
                    Label(notice.title, systemImage: notice.symbol)
                        .frame(width: theme.toolTarget, height: theme.toolTarget, alignment: .trailing)
                        .contentShape(.rect)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(theme.metadataFont)
                .help(notice.title)
                .popover(isPresented: $presented, arrowEdge: .bottom) {
                    ImageDetails(notice: notice, workspace: workspace)
                }
            }
        }
        .task(id: workspace.privacy.noticeKey(for: message)) {
            let current = await workspace.privacy.notice(for: message)
            if !Task.isCancelled { notice = current }
        }
    }
}

struct ImageDetails: View {
    let notice: ImageNotice
    let workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(notice.title, systemImage: notice.symbol).font(.headline)
            ForEach([notice.detail] + notice.notes, id: \.self) { text in
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ImagePreferences(workspace: workspace)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }
}
