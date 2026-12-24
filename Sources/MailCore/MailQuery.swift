import Foundation

struct MailQuery {
    private enum Term {
        case recipient(String)
        case text(String, Data?)
        case localized(String, Data)
    }

    private let terms: [Term]
    private let address: String

    init(_ query: String, in space: MailSpace, locale: Locale? = nil) {
        address = space.address.lowercased()
        terms = query.split(whereSeparator: \.isWhitespace).map { word in
            if word.lowercased().hasPrefix("to:") {
                return .recipient(word.dropFirst(3).lowercased())
            }
            let text = String(word)
            guard let locale else { return .text(text, nil) }
            let lowercase = text.lowercased(with: locale)
            if text.unicodeScalars.allSatisfy(\.isASCII) {
                return .text(text, Data(lowercase.utf8))
            }
            let folded = lowercase.folding(options: .diacriticInsensitive, locale: locale)
            guard !folded.isEmpty, folded.unicodeScalars.allSatisfy(\.isASCII) else { return .text(text, nil) }
            return .localized(text, Data(folded.utf8))
        }
    }

    func matches(_ thread: MailThread, indexedText: Data? = nil, cachedFields: [String]? = nil) -> Bool {
        lazy var fields = cachedFields ?? thread.searchFields
        return terms.allSatisfy { term in
            switch term {
            case .recipient(let alias):
                return thread.messages.contains { ($0.deliveredTo?.lowercased() ?? address) == alias }
            case .text(let word, let bytes):
                if let bytes, let indexedText { return indexedText.range(of: bytes) != nil }
                return fields.contains { $0.localizedStandardContains(word) }
            case .localized(let word, let candidate):
                if let indexedText, indexedText.range(of: candidate) == nil { return false }
                return fields.contains { $0.localizedStandardContains(word) }
            }
        }
    }
}

final class MailCatalog: Sendable {
    let threads: [MailThread]
    let aliases: [String]
    private let locale: Locale
    private let index: [(text: Data?, fields: [String]?)]

    init(_ threads: [MailThread]) {
        self.threads = threads
        aliases = Set(threads.lazy.flatMap(\.messages).compactMap(\.deliveredTo)).sorted()
        let locale = Locale.current
        self.locale = locale
        index = threads.map { thread in
            let fields = thread.searchFields
            if thread.messages.contains(where: \.needsHTMLText) { return (nil, fields) }
            let text = fields.joined(separator: "\n")
            guard text.unicodeScalars.allSatisfy({ $0.isASCII || CharacterSet.punctuationCharacters.contains($0) })
            else { return (nil, nil) }
            return (Data(text.lowercased(with: locale).utf8), nil)
        }
    }

    func matching(_ search: String, in space: MailSpace, cancelled: () -> Bool = { false }) -> [MailThread] {
        guard !search.isEmpty else { return threads }
        let query = MailQuery(search, in: space, locale: locale == .current ? locale : nil)
        var matches: [MailThread] = []
        for offset in threads.indices {
            if offset.isMultiple(of: 64), cancelled() { return [] }
            let thread = threads[offset]
            let entry = index[offset]
            if query.matches(thread, indexedText: entry.text, cachedFields: entry.fields) { matches.append(thread) }
        }
        return matches
    }
}

extension MailThread {
    fileprivate var searchFields: [String] {
        let headings = if case .html = latest.body { [subject] } else { [subject, preview] }
        return headings + messages.flatMap { [$0.sender, $0.address, $0.readableText] }
    }
}
