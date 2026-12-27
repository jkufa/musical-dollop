import AppKit
import MailCore
import SwiftUI

struct InboxList: NSViewRepresentable {
    let threads: [MailThread]
    let selectedIndex: Int?
    let onSelect: (Int) -> Void
    var space: MailSpace = .work
    var mail: AccountMail?
    var onCorrect: ((Int, Int) -> Void)?
    var workspace: Workspace?
    @Environment(\.mailTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = InboxScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let table = context.coordinator.table
        table.identifier = NSUserInterfaceItemIdentifier("InboxTable")
        table.setAccessibilityLabel("Conversations")
        table.style = .plain
        table.headerView = nil
        table.rowSizeStyle = .custom
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.allowsEmptySelection = false
        table.allowsTypeSelect = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Conversation")))
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.onReselect = { [weak coordinator = context.coordinator] in coordinator?.reselectThread() }
        table.rowMenu = { [weak coordinator = context.coordinator] row in coordinator?.menu(for: row) }
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_: NSScrollView, context: Context) {
        context.coordinator.apply(self, theme: theme)
    }

    private func content(at row: Int, theme: MailTheme, selection: RowSelection) -> InboxRow {
        let thread = threads[row]
        return InboxRow(
            thread: thread, theme: theme, selection: selection,
            focus: mail?.focusRow(for: thread), showsCategory: mail?.mailbox == .allMail, workspace: workspace)
    }

    private struct Target {
        let space: MailSpace
        let thread: Int
        let message: Int
        let included: Bool
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let table = ConversationTable()
        private var list: InboxList?
        private var theme: MailTheme?
        private var applying = false
        private var rowHeights: [Density: CGFloat] = [:]
        private var positions: [MailSpace: (row: Int, offset: CGFloat)] = [:]

        func apply(_ next: InboxList, theme: MailTheme) {
            applying = true
            defer { applying = false }
            if table.isEnabled != next.isEnabled { table.isEnabled = next.isEnabled }

            let switched = list?.space != next.space
            if switched, let previousSpace = list?.space {
                positions[previousSpace] = viewportAnchor()
            }
            let changedInbox = switched || list?.threads != next.threads
            let changedStyle = self.theme != theme
            let changedDensity = self.theme?.density != theme.density
            let oldCount = list?.threads.count ?? 0
            let previous = list?.selectedIndex
            let selection = next.selectedIndex
            let anchor = switched ? positions[next.space] : (changedDensity && !changedInbox ? viewportAnchor() : nil)
            list = next
            self.theme = theme

            if let first = next.threads.first, changedDensity || oldCount == 0 {
                table.rowHeight = rowHeight(first, theme: theme)
            }
            if switched || abs(next.threads.count - oldCount) > 1 {
                table.reloadData()
            } else if changedStyle || changedInbox || next.mail != nil {
                if oldCount != next.threads.count {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0
                        table.noteNumberOfRowsChanged()
                    }
                }
                table.enumerateAvailableRowViews { _, row in
                    self.refresh(row)
                }
            }

            select(selection, restoring: anchor, reveal: changedInbox || previous != selection)
        }

        private func select(_ selection: Int?, restoring anchor: (row: Int, offset: CGFloat)?, reveal: Bool) {
            if let selection, selection >= 0, selection < table.numberOfRows {
                if table.selectedRow != selection {
                    table.selectRowIndexes(IndexSet(integer: selection), byExtendingSelection: false)
                }
                if let anchor, anchor.row >= 0, anchor.row < table.numberOfRows {
                    let row = table.rect(ofRow: anchor.row)
                    let offset = min(anchor.offset, max(0, table.visibleRect.height - row.height))
                    table.scroll(NSPoint(x: 0, y: row.minY - offset))
                } else if reveal {
                    table.scrollRowToVisible(selection)
                }
            } else if table.selectedRow >= 0 {
                table.deselectAll(nil)
            }
        }

        private func rowHeight(_ first: MailThread, theme: MailTheme) -> CGFloat {
            if let cached = rowHeights[theme.density] { return cached }
            let sample = NSHostingView(rootView: InboxRow(thread: first, theme: theme, selection: .ordinary))
            let height = sample.fittingSize.height.rounded(.up)
            rowHeights[theme.density] = height
            return height
        }

        private func viewportAnchor() -> (row: Int, offset: CGFloat)? {
            let visible = table.rows(in: table.visibleRect)
            guard visible.length > 0 else { return nil }
            let row = visible.contains(table.selectedRow) ? table.selectedRow : visible.location
            return (row, table.rect(ofRow: row).minY - table.visibleRect.minY)
        }

        private func selection(at row: Int) -> RowSelection {
            (table.rowView(atRow: row, makeIfNecessary: false) as? InboxRowView)?.selection ?? .ordinary
        }

        private func refresh(_ row: Int) {
            guard let list, list.threads.indices.contains(row), let theme,
                let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSHostingView<InboxRow>
            else { return }
            let content = list.content(at: row, theme: theme, selection: selection(at: row))
            guard cell.rootView != content else { return }
            cell.rootView = content
        }

        func numberOfRows(in _: NSTableView) -> Int {
            list?.threads.count ?? 0
        }

        func tableView(_ tableView: NSTableView, rowViewForRow _: Int) -> NSTableRowView? {
            let identifier = NSUserInterfaceItemIdentifier("ConversationRow")
            if let row = tableView.makeView(withIdentifier: identifier, owner: self) as? InboxRowView { return row }
            let row = InboxRowView()
            row.identifier = identifier
            return row
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let list, let theme, let identifier = tableColumn?.identifier else { return nil }
            let content = list.content(at: row, theme: theme, selection: selection(at: row))
            if let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSHostingView<InboxRow> {
                cell.rootView = content
                return cell
            }
            let cell = NSHostingView(rootView: content)
            cell.identifier = identifier
            cell.sizingOptions = []
            return cell
        }

        func tableViewSelectionDidChange(_: Notification) {
            let row = table.selectedRow
            guard !applying, let list, list.threads.indices.contains(row), row != list.selectedIndex else { return }
            list.onSelect(list.threads[row].id)
        }

        func menu(for row: Int) -> NSMenu? {
            guard let list, let mail = list.mail, list.onCorrect != nil, list.threads.indices.contains(row) else {
                return nil
            }
            let thread = list.threads[row]
            let match = mail.focusRow(for: thread)
            guard mail.canChangeFocus(thread: thread.id, message: match.message) else { return nil }
            let menu = NSMenu()
            let item = menu.addItem(
                withTitle: match.inFocus ? "Remove from Focus" : "Add to Focus",
                action: #selector(correct(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Target(
                space: list.space, thread: thread.id, message: match.message.id, included: match.inFocus)
            return menu
        }

        @objc private func correct(_ item: NSMenuItem) {
            guard let target = item.representedObject as? Target, let list, let mail = list.mail,
                target.space == list.space, let thread = mail.thread(target.thread)
            else { return }
            let current = mail.focusRow(for: thread)
            guard current.message.id == target.message, current.inFocus == target.included else { return }
            list.onCorrect?(target.thread, target.message)
        }

        func reselectThread() {
            let row = table.selectedRow
            guard let list, row == list.selectedIndex, list.threads.indices.contains(row) else { return }
            list.onSelect(list.threads[row].id)
        }

    }
}

final class ConversationTable: NSTableView {
    var onReselect: (() -> Void)?
    var rowMenu: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        return isEnabled && index >= 0 ? rowMenu?(index) : nil
    }

    override func mouseDown(with event: NSEvent) {
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        if isEnabled, clicked >= 0, clicked == selectedRow, event.clickCount == 1 { onReselect?() }
        super.mouseDown(with: event)
    }
}

final class InboxRowView: NSTableRowView {
    override var isSelected: Bool { didSet { showSelection() } }
    override var isEmphasized: Bool { didSet { showSelection() } }

    var selection: RowSelection {
        guard isSelected else { return .ordinary }
        return isEmphasized ? .emphasized : .unemphasized
    }

    private func showSelection() {
        for case let cell as NSHostingView<InboxRow> in subviews where cell.rootView.selection != selection {
            cell.rootView.selection = selection
        }
    }
}

private final class InboxScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let table = documentView as? NSTableView,
            let column = table.tableColumns.first, contentSize.width > 0, column.width != contentSize.width
        else { return }
        column.width = contentSize.width
    }
}

struct InboxRow: View, Equatable {
    let thread: MailThread
    let theme: MailTheme
    var selection: RowSelection
    var focus: FocusRow?
    var showsCategory = false
    var workspace: Workspace?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var selected: Bool { selection != .ordinary }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.thread == rhs.thread && lhs.theme == rhs.theme && lhs.selection == rhs.selection
            && lhs.focus == rhs.focus && lhs.showsCategory == rhs.showsCategory && lhs.workspace === rhs.workspace
    }

    static func outlineWidth(_ selection: RowSelection, differentiateWithoutColor: Bool) -> CGFloat {
        selection == .emphasized && differentiateWithoutColor ? 2 : 1
    }

    var body: some View {
        let colors = theme.colors.inboxRow(selection)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: (focus?.message ?? thread.latest).sender)
                    .font(theme.senderFont)
                    .replacingStyle(with: theme.colors.text)
                    .lineLimit(1)
                    .overlay(alignment: .leading) {
                        if thread.unread {
                            Circle()
                                .fill(colors.unread)
                                .frame(width: 7, height: 7)
                                .offset(x: -13)
                        }
                    }
                if thread.messages.count > 1 {
                    Text(thread.messages.count, format: .number)
                        .accessibilityLabel("\(thread.messages.count) messages")
                        .font(theme.metadataFont).foregroundStyle(colors.detail)
                }
                Spacer(minLength: 0)
                if let focus {
                    if showsCategory, let name = focus.category {
                        Text(verbatim: name + "  ·").font(theme.metadataFont).foregroundStyle(colors.detail)
                            .lineLimit(1).truncationMode(.tail).frame(maxWidth: 105, alignment: .trailing)
                    } else if focus.newerCount > 0 {
                        let count = focus.newerCount
                        Text(count == 1 ? "1 newer reply  ·" : "\(count) newer replies  ·")
                            .font(theme.metadataFont.weight(.medium)).foregroundStyle(colors.detail)
                            .lineLimit(1).fixedSize()
                    }
                }
                Text(verbatim: (focus?.message ?? thread.latest).timestamp)
                    .font(theme.metadataFont)
                    .foregroundStyle(colors.detail)
                    .fixedSize()
            }
            HStack(spacing: 6) {
                Text(thread.subject)
                    .font(theme.listSubjectFont)
                    .replacingStyle(with: theme.colors.text)
                    .lineLimit(1)
                if workspace?.hasJevSuggestion(in: thread) == true {
                    JevIndicator().environment(\.mailTheme, theme)
                }
            }
            Text(verbatim: focus?.preview ?? thread.preview)
                .font(theme.previewFont)
                .foregroundStyle(colors.detail)
                .lineLimit(theme.previewLines, reservesSpace: true)
        }
        .padding(.vertical, theme.rowVerticalPadding)
        .padding(.leading, theme.rowInset + 12)
        .padding(.trailing, theme.rowInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 8)
                    .fill(colors.fill)
                    .strokeBorder(
                        colors.outline,
                        lineWidth: Self.outlineWidth(
                            selection, differentiateWithoutColor: differentiateWithoutColor)
                    )
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
            }
        }
        .overlay(alignment: .bottom) {
            if !selected {
                divider.padding(.leading, theme.rowInset + 12)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityValue(thread.unread ? "Unread" : "Read")
    }

    @ViewBuilder private var divider: some View {
        if let separator = theme.colors.separator.replacement {
            Rectangle().fill(separator).frame(height: 1)
        } else {
            Divider()
        }
    }
}
