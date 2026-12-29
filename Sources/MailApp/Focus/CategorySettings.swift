import MailCore
import SwiftUI

@Observable
final class CategorySettings {
    private(set) var styles: [String: CategoryAppearance] = [:]
    var editing: String?
    private(set) var targetThread: Int?
    var presented = false

    init(styles: [MailCategoryStyle] = []) {
        for style in styles {
            guard let color = CategoryColor(rawValue: style.color),
                let emoji = CategoryAppearance.customEmoji(style.emoji)
            else { continue }
            self.styles[style.name] = CategoryAppearance(emoji: emoji, color: color)
        }
    }

    func names(in space: MailSpace) -> [String] {
        let defaults = ["Jobs", space == .work ? "Projects" : "Family", "Travel", "Shopping", "Reading"]
        return defaults
            + styles.keys.filter { !defaults.contains($0) }.sorted { left, right in
                left.localizedStandardCompare(right) == .orderedAscending
            }
    }

    func present(_ name: String? = nil, for thread: Int? = nil) {
        editing = name
        targetThread = thread
        presented = true
    }

    func save(_ name: String, appearance: CategoryAppearance, in space: MailSpace, database: MailDatabase) throws {
        let style = MailCategoryStyle(name: name, emoji: appearance.emoji, color: appearance.color.rawValue)
        try database.saveCategoryStyle(style, in: space)
        styles[name] = appearance
    }
}

extension Workspace {
    var categoryNames: [String] { session.categorySettings.names(in: space) }

    func appearance(for name: String) -> CategoryAppearance {
        session.categorySettings.styles[name] ?? .suggested(for: name)
    }

    var focusSheetOpen: Bool {
        get { session.categorySettings.presented }
        set { session.categorySettings.presented = newValue }
    }

    func saveCategory(_ name: String, appearance: CategoryAppearance) throws {
        let settings = session.categorySettings
        guard let database else { throw MailStoreError.database }
        guard settings.editing == name || categoryNameError(name) == nil else { throw MailStoreError.invalidChange }
        try settings.save(name, appearance: appearance, in: space, database: database)
        settings.presented = false
        if let thread = settings.targetThread { categorize(thread: thread, as: name) }
    }

    func categoryNameError(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        guard name.count <= 64 else { return "Use 64 characters or fewer." }
        guard !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return "Use a single line without control characters."
        }
        let reserved =
            (mailSections + mailFilters).map(\.displayName)
            + ["Uncategorized", "Inbox", "Categories", "Receipts"]
        let used = (categoryNames + reserved).contains { name.caseInsensitiveCompare($0) == .orderedSame }
        return used ? "That name is already in use." : nil
    }
}

struct CategorySettingsSheet: View {
    let workspace: Workspace
    let editing: String?
    @State private var name: String
    @State private var appearance: CategoryAppearance
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(workspace: Workspace) {
        self.workspace = workspace
        let category = workspace.session.categorySettings.editing
        editing = category
        name = category ?? ""
        appearance = workspace.appearance(for: category ?? "")
    }

    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = editing == nil ? workspace.categoryNameError(title) : nil
        let status = problem ?? (failed ? "Couldn’t save the category. Try again." : nil)
        VStack(alignment: .leading, spacing: 16) {
            Text(editing == nil ? "New category" : "Category appearance").font(.title2.bold())
            if editing == nil {
                TextField("Category name", text: $name)
                    .onChange(of: name) { previous, next in
                        if appearance == .suggested(for: previous) { appearance = .suggested(for: next) }
                    }
            }
            CategoryLabel(name: title.isEmpty ? "Preview" : title, appearance: appearance)
                .lineLimit(1).font(.headline).help(title)
            CategoryAppearancePicker(appearance: $appearance, focusesSelection: editing != nil)
            ProblemLabel(" ").hidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if let status { ProblemLabel(status).lineLimit(1) }
                }
                .padding(.vertical, -6)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Create Category" : "Save") {
                    do {
                        try workspace.saveCategory(title, appearance: appearance)
                    } catch {
                        failed = true
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.isEmpty || problem != nil)
            }
        }
        .padding(22)
        .frame(width: 386)
    }
}
