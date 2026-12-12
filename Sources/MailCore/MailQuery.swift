import Foundation

struct MailQuery {
    private enum Term {
        case recipient(String)
        case text(String, Data?)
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
            let bytes = locale.flatMap { locale in
                text.unicodeScalars.allSatisfy(\.isASCII) ? Data(text.lowercased(with: locale).utf8) : nil
            }
            return .text(text, bytes)
        }
    }

    func matches(_ thread: MailThread, indexedText: Data? = nil) -> Bool {
        terms.allSatisfy { term in
            switch term {
            case .recipient(let alias):
                return thread.messages.contains { ($0.deliveredTo?.lowercased() ?? address) == alias }
            case .text(let word, let bytes):
                if let bytes, let indexedText { return indexedText.range(of: bytes) != nil }
                return thread.searchFields.contains { $0.localizedStandardContains(word) }
            }
        }
    }
}

struct MailCatalog: Sendable {
    let threads: [MailThread]
    let aliases: [String]
    private let locale: Locale
    private let index: [Data?]

    init(_ threads: [MailThread]) {
        self.threads = threads
        aliases = Set(threads.lazy.flatMap(\.messages).compactMap(\.deliveredTo)).sorted()
        let locale = Locale.current
        self.locale = locale
        index = threads.map { thread in
            let text = thread.searchFields.joined(separator: "\n")
            guard text.unicodeScalars.allSatisfy({ $0.isASCII || CharacterSet.punctuationCharacters.contains($0) })
            else { return nil }
            return Data(text.lowercased(with: locale).utf8)
        }
    }

    func matching(_ search: String, in space: MailSpace, including includes: (MailThread) -> Bool) -> [MailThread] {
        guard !search.isEmpty else { return threads.filter(includes) }
        let query = MailQuery(search, in: space, locale: locale == .current ? locale : nil)
        return threads.indices.compactMap { offset in
            let thread = threads[offset]
            guard includes(thread), query.matches(thread, indexedText: index[offset]) else { return nil }
            return thread
        }
    }
}

extension MailThread {
    fileprivate var searchFields: [String] {
        [subject, preview]
            + messages.flatMap { message in
                switch message.body {
                case .plain(let text), .html(let text): [message.sender, message.address, text]
                }
            }
    }
}
