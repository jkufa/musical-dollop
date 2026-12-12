import AppKit
import MailCore
import SwiftUI

struct InboxList: NSViewRepresentable {
    let threads: [MailThread]
    let selectedIndex: Int?
    let onSelect: (Int) -> Void
    var space: MailSpace = .work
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
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_: NSScrollView, context: Context) {
        context.coordinator.apply(self, theme: theme)
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let table = ConversationTable()
        private var list: InboxList?
        private var theme: MailTheme?
        private var applying = false
        private var rowHeights: [(theme: MailTheme, height: CGFloat)] = []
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
            let oldCount = list?.threads.count ?? 0
            let previous = list?.selectedIndex
            let selection = next.selectedIndex
            let anchor = switched ? positions[next.space] : (changedStyle && !changedInbox ? viewportAnchor() : nil)
            list = next
            self.theme = theme

            if let first = next.threads.first, changedStyle || oldCount == 0 {
                table.rowHeight = rowHeight(first, theme: theme)
            }
            if switched || abs(next.threads.count - oldCount) > 1 {
                table.reloadData()
            } else if changedStyle || changedInbox {
                if oldCount != next.threads.count {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0
                        table.noteNumberOfRowsChanged()
                    }
                }
                table.enumerateAvailableRowViews { _, row in
                    self.refresh(row)
                }
            } else if previous != selection {
                refresh(previous)
                refresh(selection)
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
            if let cached = rowHeights.first(where: { $0.theme == theme }) { return cached.height }
            let sample = NSHostingView(rootView: InboxRow(thread: first, theme: theme, selected: false))
            let height = sample.fittingSize.height.rounded(.up)
            rowHeights.append((theme, height))
            return height
        }

        private func viewportAnchor() -> (row: Int, offset: CGFloat)? {
            let visible = table.rows(in: table.visibleRect)
            guard visible.length > 0 else { return nil }
            let row = visible.contains(table.selectedRow) ? table.selectedRow : visible.location
            return (row, table.rect(ofRow: row).minY - table.visibleRect.minY)
        }

        private func refresh(_ row: Int?) {
            guard let row, let list, list.threads.indices.contains(row), let theme,
                let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSHostingView<InboxRow>
            else { return }
            let selected = row == list.selectedIndex
            let current = cell.rootView
            guard current.thread != list.threads[row] || current.selected != selected || current.theme != theme else {
                return
            }
            cell.rootView = InboxRow(thread: list.threads[row], theme: theme, selected: selected)
        }

        func numberOfRows(in _: NSTableView) -> Int {
            list?.threads.count ?? 0
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let list, let theme, let identifier = tableColumn?.identifier else { return nil }
            let content = InboxRow(thread: list.threads[row], theme: theme, selected: row == list.selectedIndex)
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

        func reselectThread() {
            let row = table.selectedRow
            guard let list, row == list.selectedIndex, list.threads.indices.contains(row) else { return }
            list.onSelect(list.threads[row].id)
        }

    }
}

final class ConversationTable: NSTableView {
    var onReselect: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        if isEnabled, clicked >= 0, clicked == selectedRow, event.clickCount == 1 { onReselect?() }
        super.mouseDown(with: event)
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

struct InboxRow: View {
    let thread: MailThread
    let theme: MailTheme
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(thread.latest.sender)
                    .font(theme.senderFont)
                    .lineLimit(1)
                    .overlay(alignment: .leading) {
                        if thread.unread {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 7, height: 7)
                                .offset(x: -13)
                        }
                    }
                Spacer(minLength: 0)
                Text(thread.latest.timestamp)
                    .font(theme.metadataFont)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Text(thread.subject)
                .font(theme.listSubjectFont)
                .lineLimit(1)
            Text(thread.preview)
                .font(theme.previewFont)
                .foregroundStyle(.secondary)
                .lineLimit(theme.previewLines, reservesSpace: true)
        }
        .padding(.vertical, theme.rowVerticalPadding)
        .padding(.leading, theme.rowInset + 12)
        .padding(.trailing, theme.rowInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.accentColor.opacity(0.14))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
            }
        }
        .overlay(alignment: .bottom) {
            if !selected {
                Divider().padding(.leading, theme.rowInset + 12)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityValue(thread.unread ? "Unread" : "Read")
    }
}
