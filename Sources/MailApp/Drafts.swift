import Foundation
import MailCore
import Observation

@Observable
final class DraftEditor: Identifiable {
    let id: UUID
    var extraFields: Bool
    var editingHeader = false
    @ObservationIgnored lazy var bodyView = DraftText.BodyView(draft: draft)
    var draft: Draft {
        didSet { changed() }
    }
    private let changed: () -> Void

    init(_ draft: Draft, changed: @escaping () -> Void) {
        id = draft.id
        extraFields = !draft.copies.isEmpty || !draft.blindCopies.isEmpty
        self.draft = draft
        self.changed = changed
    }
}

@Observable
final class DraftLibrary {
    private(set) var editors: [DraftEditor] = []
    private(set) var warning: String?
    private var file: DraftFile?
    private var pending: Task<Void, Never>?

    init(file: DraftFile?) {
        do {
            let saved = try file?.load() ?? []
            self.file = file
            editors = saved.map(editor)
        } catch {
            warning = "Couldn’t open saved drafts. Changes will stay in this session."
        }
    }

    private func editor(_ draft: Draft) -> DraftEditor {
        DraftEditor(draft) { [weak self] in self?.scheduleSave() }
    }

    func start(_ draft: Draft) -> DraftEditor {
        let new = editor(draft)
        editors.insert(new, at: 0)
        save()
        return new
    }

    func remove(_ editor: DraftEditor) {
        editors.removeAll { $0 === editor }
        save()
    }

    private func scheduleSave() {
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.save()
        }
    }

    func save() {
        pending?.cancel()
        pending = nil
        guard let file else { return }
        do {
            try file.save(editors.map(\.draft))
            warning = nil
        } catch {
            warning = "Couldn’t save drafts. Keep Delight open and try again."
        }
    }
}
