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
    var move: FilingMove?
    @Environment(\.mailTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var section: Section {
        Section(space: space, mailbox: mail?.mailbox, category: mail?.selectedCategory, search: mail?.search)
    }

    private var selectedThread: Int? {
        selectedIndex.flatMap { threads.indices.contains($0) ? threads[$0].id : nil }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = InboxScrollView()
        scroll.verticalScroller = ScrollerSkippedByTab()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let table = context.coordinator.table
        table.identifier = NSUserInterfaceItemIdentifier("InboxTable")
        table.setAccessibilityLabel("Conversations")
        table.style = .plain
        table.backgroundColor = MailColors.tableBackground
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
        let duration = context.transaction.disablesAnimations ? 0 : theme.motion(reduceMotion: reduceMotion).rowDuration
        context.coordinator.apply(self, theme: theme, duration: duration)
    }

    private func content(at row: Int, theme: MailTheme, in view: InboxRowView?) -> InboxRow {
        let thread = threads[row]
        return InboxRow(
            thread: thread, theme: theme, selection: view?.selection ?? .ordinary,
            aboveSelection: view?.isNextRowSelected ?? false,
            viewed: mail.map { !$0.isUnread(thread) } ?? false,
            focus: mail?.focusRow(for: thread), showsCategory: mail?.mailbox == .allMail, workspace: workspace,
            listContrast: contrast)
    }

    private struct Section: Equatable {
        let space: MailSpace
        let mailbox: Mailbox?
        let category: String?
        let search: String?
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

        func apply(_ next: InboxList, theme: MailTheme, duration: TimeInterval) {
            applying = true
            defer { applying = false }
            let move = rowMove(to: next, theme: theme)
            if table.isEnabled != next.isEnabled { table.isEnabled = next.isEnabled }

            let switched = list?.space != next.space
            if switched, let previousSpace = list?.space {
                positions[previousSpace] = viewportAnchor()
            }
            let changedInbox = switched || list?.threads != next.threads
            let changedStyle = self.theme != theme || list?.contrast != next.contrast
            let changedDensity = self.theme?.density != theme.density
            let oldCount = list?.threads.count ?? 0
            let reveals = list?.selectedThread != next.selectedThread || list?.section != next.section
            let anchor =
                if switched {
                    positions[next.space]
                } else if changedInbox {
                    reveals || isInView(move) ? nil : heldAnchor(in: next.threads)
                } else {
                    changedDensity ? viewportAnchor() : nil
                }
            let uncovers = reveals && move?.change != .leaves && isCoveringNextRow(list?.selectedIndex)
            if uncovers { finishMoving() }
            list = next
            self.theme = theme

            if let move, duration > 0, canAnimate(move, revealing: reveals) {
                animate(move, duration: duration, restarting: uncovers)
                refreshRows()
            } else {
                let interrupted = (changedInbox || changedDensity) && table.isMoving
                if let first = next.threads.first, changedDensity || oldCount == 0 {
                    table.rowHeight = rowHeight(first, theme: theme)
                }
                if switched || interrupted || abs(next.threads.count - oldCount) > 1 {
                    table.reloadData()
                } else if changedStyle || changedInbox || next.mail != nil {
                    if oldCount != next.threads.count {
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0
                            table.noteNumberOfRowsChanged()
                        }
                    }
                    refreshRows()
                }
            }

            select(next.selectedIndex, restoring: anchor, reveal: reveals)
        }

        private func rowMove(to next: InboxList, theme: MailTheme) -> RowMove? {
            guard let list, let move = next.move, move.id != list.move?.id, table.isEnabled, next.isEnabled,
                list.section == next.section, self.theme?.density == theme.density
            else { return nil }
            return RowMove(of: move.thread, from: list.threads, to: next.threads)
        }

        private func isInView(_ move: RowMove?) -> Bool {
            move?.isInView(table.visibleRect, rowHeight: table.rowHeight) ?? false
        }

        private func isCovered(_ move: RowMove) -> Bool {
            list?.selectedIndex == move.row
        }

        private func canAnimate(_ move: RowMove, revealing: Bool) -> Bool {
            let hasBeenDrawn = table.layer != nil
            guard let list, hasBeenDrawn, move.change == .leaves || isCovered(move) else { return false }
            return move.keepsViewportStill(
                table.visibleRect, rowHeight: table.rowHeight, count: list.threads.count,
                revealing: revealing ? list.selectedIndex : nil)
        }

        private func animate(_ move: RowMove, duration: TimeInterval, restarting: Bool) {
            let rows = IndexSet(integer: move.row)
            let leaving = move.change == .leaves ? rowView(at: move.row) : nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                switch move.change {
                case .leaves: table.removeRows(at: rows, withAnimation: .effectFade)
                case .returns: table.insertRows(at: rows, withAnimation: .effectFade)
                }
            }
            if move.change == .returns { rowView(at: move.row)?.stopAnimating() }
            leaving?.leave(fading: isCovered(move) || move.row == table.numberOfRows)
            let first = move.change == .leaves ? move.row : move.row + 1
            guard first < table.numberOfRows else { return }
            let start = restarting ? -table.rowHeight : rowView(at: first)?.slideOffset
            if let start {
                table.enumerateAvailableRowViews { view, row in
                    if row >= first { (view as? InboxRowView)?.slide(from: start) }
                }
            }
        }

        private func isCoveringNextRow(_ row: Int?) -> Bool {
            guard let row, row + 1 < table.numberOfRows, let card = rowView(at: row), let next = rowView(at: row + 1)
            else { return false }
            return next.shownFrame.minY < card.shownFrame.maxY - 0.5
        }

        private func finishMoving() {
            table.enumerateAvailableRowViews { view, row in
                if row < 0 { view.isHidden = true } else { (view as? InboxRowView)?.stopAnimating() }
            }
        }

        private func refreshRows() {
            table.enumerateAvailableRowViews { _, row in self.refresh(row) }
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

        private func heldAnchor(in threads: [MailThread]) -> (row: Int, offset: CGFloat)? {
            let viewport = table.visibleRect
            guard let list, viewport.minY > 0, let visible = Range(table.rows(in: viewport)) else { return nil }
            let selected = visible.filter { $0 == table.selectedRow && viewport.contains(table.rect(ofRow: $0)) }
            return (selected + visible).lazy.compactMap { row in
                let thread = list.threads[row].id
                return threads.indices.first { threads[$0].id == thread }.map { kept in
                    (kept, self.table.rect(ofRow: row).minY - viewport.minY)
                }
            }.first
        }

        private func rowView(at row: Int) -> InboxRowView? {
            table.rowView(atRow: row, makeIfNecessary: false) as? InboxRowView
        }

        private func refresh(_ row: Int) {
            guard let list, list.threads.indices.contains(row), let theme,
                let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSHostingView<InboxRow>
            else { return }
            let content = list.content(at: row, theme: theme, in: rowView(at: row))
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
            row.wantsLayer = true
            row.identifier = identifier
            return row
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let list, let theme, let identifier = tableColumn?.identifier else { return nil }
            let content = list.content(at: row, theme: theme, in: rowView(at: row))
            if let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSHostingView<InboxRow> {
                cell.rootView = content
                return cell
            }
            let cell = NSHostingView(rootView: content)
            cell.identifier = identifier
            cell.sizingOptions = []
            return cell
        }

        func tableView(_: NSTableView, didAdd _: NSTableRowView, forRow row: Int) {
            guard !applying, row > 0, rowView(at: row - 1)?.isAnimating == true else { return }
            finishMoving()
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

    var isMoving: Bool {
        var moving = false
        enumerateAvailableRowViews { view, row in
            let atRest = row >= 0 && view.frame.minY == self.rect(ofRow: row).minY
            moving = moving || !atRest || (view as? InboxRowView)?.isAnimating == true
        }
        return moving
    }

    private func shownRow(at point: NSPoint) -> Int {
        guard isMoving else { return row(at: point) }
        let shown = subviews.compactMap { $0 as? InboxRowView }
            .filter { row(for: $0) >= 0 && $0.shownFrame.contains(point) }
        let uncovered = shown[(shown.lastIndex(where: \.isSelected) ?? 0)...]
        return uncovered.min { abs($0.shownFrame.midY - point.y) < abs($1.shownFrame.midY - point.y) }
            .map(row(for:)) ?? -1
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = shownRow(at: convert(event.locationInWindow, from: nil))
        return isEnabled && index >= 0 ? rowMenu?(index) : nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = shownRow(at: point)
        if isEnabled, clicked >= 0, clicked == selectedRow, event.clickCount == 1 { onReselect?() }
        guard isEnabled, clicked != row(at: point) else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)
        if clicked >= 0 { selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false) }
    }
}

final class InboxRowView: NSTableRowView {
    override var isSelected: Bool { didSet { showSelection() } }
    override var isEmphasized: Bool { didSet { showSelection() } }
    override var isNextRowSelected: Bool { didSet { showSelection() } }

    var selection: RowSelection {
        guard isSelected else { return .ordinary }
        return isEmphasized ? .emphasized : .unemphasized
    }

    var isAnimating: Bool { layer?.animationKeys()?.isEmpty == false }

    var shownFrame: NSRect { isAnimating ? layer?.presentation()?.frame ?? frame : frame }

    func leave(fading: Bool) {
        isSelected = false
        isNextRowSelected = false
        isHidden = !fading
        layer?.zPosition = -1
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stopAnimating()
        isHidden = false
        layer?.zPosition = 0
    }

    var slideOffset: CGFloat? {
        guard let layer, let slide = layer.animation(forKey: "position") as? CABasicAnimation,
            let start = slide.fromValue as? CGPoint
        else { return nil }
        return start.y - layer.position.y
    }

    func slide(from offset: CGFloat) {
        guard let current = slideOffset, abs(current - offset) > 0.5, let layer,
            let slide = layer.animation(forKey: "position")?.copy() as? CABasicAnimation
        else { return }
        slide.fromValue = NSPoint(x: layer.position.x, y: layer.position.y + offset)
        layer.add(slide, forKey: "position")
    }

    func stopAnimating() {
        layer?.removeAllAnimations()
        alphaValue = 1
    }

    private func showSelection() {
        for case let cell as NSHostingView<InboxRow> in subviews {
            var row = cell.rootView
            row.selection = selection
            row.aboveSelection = isNextRowSelected
            if row != cell.rootView { cell.rootView = row }
        }
    }
}

private final class ScrollerSkippedByTab: NSScroller {
    override static var isCompatibleWithOverlayScrollers: Bool { true }
    override var acceptsFirstResponder: Bool { false }
}

private final class InboxScrollView: NSScrollView {
    private var isOffered: Bool { (documentView as? NSTableView)?.isEnabled == true }

    override func isAccessibilityElement() -> Bool { isOffered && super.isAccessibilityElement() }
    override func accessibilityChildren() -> [Any]? { isOffered ? super.accessibilityChildren() : [] }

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
    var aboveSelection = false
    var viewed = false
    var focus: FocusRow?
    var showsCategory = false
    var workspace: Workspace?
    var listContrast: ColorSchemeContrast?

    var selected: Bool { selection != .ordinary }
    var unread: Bool { thread.unread && !viewed }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.thread == rhs.thread && lhs.theme == rhs.theme && lhs.selection == rhs.selection
            && lhs.aboveSelection == rhs.aboveSelection && lhs.viewed == rhs.viewed
            && lhs.focus == rhs.focus && lhs.showsCategory == rhs.showsCategory && lhs.workspace === rhs.workspace
            && lhs.listContrast == rhs.listContrast
    }

    var body: some View {
        let colors = theme.colors.inboxRow(selection)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: (focus?.message ?? thread.latest).sender)
                    .font(theme.senderFont)
                    .replacingStyle(with: colors.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .overlay(alignment: .leading) {
                        if unread {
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
                        .fixedSize()
                }
                Spacer(minLength: 0)
                if let focus {
                    if showsCategory, let name = focus.category {
                        note(colors) {
                            Text(verbatim: name).lineLimit(1).frame(minWidth: 44, maxWidth: 105, alignment: .trailing)
                        }
                    } else if focus.newerCount > 0 {
                        note(colors) { newerReplies(focus.newerCount).fontWeight(.medium) }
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
                    .replacingStyle(with: colors.text)
                    .lineLimit(1)
                if workspace?.hasJevSuggestion(in: thread) == true {
                    JevIndicator(style: selection == .emphasized ? colors.detail : nil).environment(\.mailTheme, theme)
                }
            }
            Text(verbatim: focus?.preview ?? thread.preview)
                .font(theme.previewFont)
                .foregroundStyle(colors.detail)
                .lineLimit(theme.previewLines, reservesSpace: true)
        }
        .padding(.vertical, theme.rowVerticalPadding)
        .padding(.leading, theme.textColumn)
        .padding(.trailing, theme.rowInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if selected {
                SelectionHighlight(selection: selection, colors: colors)
            }
        }
        .overlay(alignment: .bottom) {
            if !selected && !aboveSelection {
                divider.padding(.leading, theme.textColumn)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityValue(unread ? "Unread" : "Read")
        .transformEnvironment(\._colorSchemeContrast) { $0 = listContrast ?? $0 }
    }

    private func note(_ colors: InboxRowColors, @ViewBuilder label: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            label()
            Text(verbatim: "·").fixedSize().accessibilityHidden(true)
        }
        .font(theme.metadataFont)
        .foregroundStyle(colors.detail)
    }

    private func newerReplies(_ count: Int) -> some View {
        let full = count == 1 ? "1 newer reply" : "\(count) newer replies"
        return ViewThatFits(in: .horizontal) {
            Text(verbatim: full).fixedSize()
            Text("\(count) newer").fixedSize().accessibilityLabel(full)
        }
    }

    @ViewBuilder private var divider: some View {
        if let separator = theme.colors.separator.replacement {
            Rectangle().fill(separator).frame(height: 1)
        } else {
            Divider()
        }
    }
}
