import Foundation
import MailCore

nonisolated struct RowMove: Equatable {
    enum Change { case leaves, returns }

    let row: Int
    let change: Change

    init?(of thread: Int, from old: [MailThread], to new: [MailThread]) {
        guard abs(old.count - new.count) == 1, !old.isEmpty else { return nil }
        let leaves = old.count > new.count
        let (longer, shorter) = leaves ? (old, new) : (new, old)
        let row = shorter.indices.first { shorter[$0].id != longer[$0].id } ?? shorter.endIndex
        guard longer[row].id == thread,
            shorter.indices[row...].allSatisfy({ shorter[$0].id == longer[$0 + 1].id })
        else { return nil }
        self.row = row
        change = leaves ? .leaves : .returns
    }

    func isInView(_ visible: NSRect, rowHeight: CGFloat) -> Bool {
        let top = CGFloat(row) * rowHeight
        return top < visible.maxY && top + rowHeight > visible.minY
    }

    func keepsViewportStill(_ visible: NSRect, rowHeight: CGFloat, count: Int, revealing selection: Int?) -> Bool {
        let shownInFull = [row, selection ?? row].allSatisfy { index in
            let top = CGFloat(index) * rowHeight
            return top >= visible.minY && top + rowHeight <= visible.maxY
        }
        return shownInFull && (visible.minY <= 0 || visible.maxY <= CGFloat(count) * rowHeight)
    }
}
