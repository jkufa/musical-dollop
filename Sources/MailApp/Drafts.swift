import Foundation
import MailCore
import Observation

@Observable
final class DraftEditor: Identifiable {
    let id: UUID
    var extraFields: Bool
    var editingHeader = false
    private(set) var importTask: Task<Void, Never>?
    var importFailed = false
    var ready: Bool { importTask == nil && draft.ready }
    @ObservationIgnored lazy var bodyView = DraftText.BodyView(draft: draft)
    var draft: Draft {
        didSet { changed() }
    }
    private let changed: () -> Void

    func importFile(at url: URL) {
        guard importTask == nil else { return }
        importTask = Task {
            defer { importTask = nil }
            do {
                let data = try await Self.readFile(at: url)
                try draft.attach(name: url.lastPathComponent, data: data)
            } catch {
                importFailed = true
            }
        }
    }

    @concurrent
    private static func readFile(at url: URL) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { file.closeFile() }
        return try file.read(upToCount: 5_000_001) ?? Data()
    }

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

    func restore(_ draft: Draft) -> Bool {
        guard let index = editors.firstIndex(where: { $0.id == draft.id }) else {
            _ = start(draft)
            return false
        }
        guard editors[index].draft != draft else { return false }
        editors[index] = editor(editors[index].draft.duplicate())
        _ = start(draft)
        return true
    }

    func finishImportsAndSave() async {
        while let task = editors.lazy.compactMap(\.importTask).first {
            await task.value
        }
        save()
    }

    func remove(_ editor: DraftEditor) {
        editors.removeAll { $0 === editor }
        save()
    }

    private func scheduleSave() {
        guard let file else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
                guard let drafts = self?.editors.map(\.draft) else { return }
                try await file.autosave(drafts)
                if !Task.isCancelled { self?.warning = nil }
            } catch {
                if !Task.isCancelled { self?.warning = Self.saveWarning }
            }
        }
    }

    private static let saveWarning = "Couldn’t save drafts. Keep Delight open and try again."

    func save() {
        pending?.cancel()
        pending = nil
        guard let file else { return }
        do {
            try file.save(editors.map(\.draft))
            warning = nil
        } catch {
            warning = Self.saveWarning
        }
    }
}
