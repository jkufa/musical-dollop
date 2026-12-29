import Foundation
import MailCore
import Observation

@Observable
final class DraftEditor: Identifiable {
    let id: UUID
    let space: MailSpace
    let threadID: Int?
    var extraFields: Bool
    var editingHeader = false
    private(set) var importTask: Task<Void, Never>?
    var importFailed = false
    var ready: Bool { importTask == nil && draft.ready }
    @ObservationIgnored lazy var bodyView = DraftText.BodyView(draft: draft)
    var draft: Draft {
        didSet {
            changed(
                oldValue.detail != draft.detail || oldValue.recipient != draft.recipient
                    || oldValue.subject != draft.subject)
        }
    }
    private let changed: (Bool) -> Void

    func attach(_ choice: Result<URL, any Error>) {
        switch choice {
        case .success(let url): importFile(at: url)
        case .failure: importFailed = true
        }
    }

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

    init(_ draft: Draft, changed: @escaping (Bool) -> Void) {
        id = draft.id
        space = draft.space
        threadID = draft.threadID
        extraFields = !draft.copies.isEmpty || !draft.blindCopies.isEmpty
        self.draft = draft
        self.changed = changed
    }
}

@Observable
final class DraftLibrary {
    private(set) var editors: [DraftEditor] = [] {
        didSet {
            grouped = nil
            collectionRevision &+= 1
        }
    }
    private struct Group {
        let drafts: [DraftEditor]
        let firstByThread: [Int?: DraftEditor]

        init(_ drafts: [DraftEditor]) {
            self.drafts = drafts
            firstByThread = Dictionary(drafts.map { ($0.threadID, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    @ObservationIgnored private var grouped: [MailSpace: Group]?
    private(set) var collectionRevision = 0
    private(set) var warning: String?
    private var file: DraftFile?
    private var pending: Task<Void, Never>?

    convenience init(file: DraftFile?) {
        self.init(PreparedDrafts(file: file))
    }

    init(_ prepared: PreparedDrafts) {
        file = prepared.file
        warning = prepared.warning
        editors = prepared.saved.map(editor)
    }

    private func editor(_ draft: Draft) -> DraftEditor {
        DraftEditor(draft) { [weak self] affectsSearch in
            if affectsSearch { self?.collectionRevision &+= 1 }
            self?.scheduleSave()
        }
    }

    private func group(in space: MailSpace) -> Group? {
        let all = editors
        if grouped == nil { grouped = Dictionary(grouping: all, by: \.space).mapValues(Group.init) }
        return grouped?[space]
    }

    func drafts(in space: MailSpace) -> [DraftEditor] {
        group(in: space)?.drafts ?? []
    }

    func firstDraft(in space: MailSpace, thread: Int?) -> DraftEditor? {
        group(in: space)?.firstByThread[thread]
    }

    func start(_ draft: Draft) -> DraftEditor {
        let new = editor(draft)
        editors.insert(new, at: 0)
        save()
        return new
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
