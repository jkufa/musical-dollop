import MailCore
import OSLog
import SwiftUI

nonisolated let viewedLog = Logger(subsystem: "com.jkufa.Delight", category: "viewed")

struct UnreadConversation: Hashable {
    let space: MailSpace
    let thread: Int
    let messages: [Int]
}

extension Workspace {
    var openUnread: UnreadConversation? {
        guard showsConversation, let thread = inbox.selected, session.mail.isUnread(thread) else { return nil }
        return UnreadConversation(space: space, thread: thread.id, messages: thread.messages.map(\.id))
    }

    var uncoveredUnread: UnreadConversation? { palette || sheetPresented ? nil : openUnread }

    func markViewed() {
        if openUnread != nil { session.mail.markViewed() }
        guard session.mail.hasUnsavedViews, let database else { return }
        do {
            try session.mail.saveViewed(to: database)
        } catch {
            viewedLog.error("Couldn’t save opened mail. Trying again with the next conversation.")
        }
    }
}

struct ViewedAfterPause: ViewModifier {
    let workspace: Workspace
    var pause = Duration.seconds(1)
    @Environment(\.appearsActive) private var active

    func body(content: Content) -> some View {
        let waiting = active ? workspace.uncoveredUnread : nil
        content.task(id: waiting) {
            guard let waiting else { return }
            do { try await Task.sleep(for: pause) } catch { return }
            if workspace.uncoveredUnread == waiting { workspace.markViewed() }
        }
    }
}
