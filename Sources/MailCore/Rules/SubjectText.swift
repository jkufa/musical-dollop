import Foundation

enum SubjectText {
    static func folded(_ text: String) -> String {
        String(
            words(text).joined(separator: " ").map { char in
                switch char {
                case "“", "”", "„", "«", "»": Character("\"")
                case "‘", "’": Character("'")
                default: char
                }
            }
        )
        .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func contains(_ phrase: String, in subject: String) -> Bool {
        guard !phrase.isEmpty else { return false }
        return subject.ranges(of: phrase).contains { range in
            let before = range.lowerBound > subject.startIndex ? subject[subject.index(before: range.lowerBound)] : nil
            let after = range.upperBound < subject.endIndex ? subject[range.upperBound] : nil
            return !joins(before, phrase.first) && !joins(phrase.last, after)
        }
    }

    static func suggestedPhrase(for subject: String, comparedTo others: [String]) -> String {
        let runs = words(subject).split(whereSeparator: varies).map(Array.init)
        let samples = others.map(folded)
        let shared = runs.flatMap(phrases).map { phrase in
            let key = folded(phrase)
            return (phrase, uses: samples.count { contains(key, in: $0) })
        }
        .filter { $0.uses > 0 }
        .max { ($0.uses, $0.0.count) < ($1.uses, $1.0.count) }
        let longest = runs.map { trimmed($0.joined(separator: " ")) }.max { $0.count < $1.count }
        let phrase = shared?.0 ?? longest ?? ""
        return phrase.count > 1 ? phrase : words(subject).joined(separator: " ")
    }

    static func type(of subject: String) -> String {
        let stable = words(subject).filter { !varies($0) }.joined(separator: " ")
        return folded(stable.contains(where: \.isLetter) ? stable : subject)
    }

    static func mayNeedAttention(inFolded text: String) -> Bool {
        forwarded.matches(text) || attention.matches(text)
    }

    static func identifiesOneType(_ subject: String) -> Bool {
        let text = folded(subject)
        let descriptive = text.contains(" ") || !text.allSatisfy(\.isASCII)
        return descriptive && (2...200).contains(text.count) && !mayNeedAttention(inFolded: text)
    }

    private static let forwarded = SubjectPattern(
        #"^(\[[^\]]*\] *)*(re|fwd?|aw|wg|sv|tr|rv|antw|enc)\b[^a-z]{0,6}:"#)
    private static let attention = SubjectPattern(
        #"\b(urgent\w*|asap|emergency|immediate(ly)?|important|critical|warning|action|attention|required"#
            + #"|deadline|due|overdue|final notice|reminder|expir\w*|suspend\w*|locked|disabled"#
            + #"|security|verif\w*|confirm\w*|passwords?|passcodes?|codes?|otp|sign[ -]?in|log[ -]?in"#
            + #"|fraud\w*|suspicious|unusual|unauthori[sz]ed|breach\w*|outage|incident"#
            + #"|fail(ed|ure)|declined|rejected|cancel\w*|delay\w*|reschedul\w*"#
            + #"|time[ -]sensitive|response|requires?|requested|approval|needs? (help|you)|from hr"#
            + #"|requests? (your|a (meeting|call)|for (help|review|approval))"#
            + #"|next steps?|phone screen\w*|are you available|availability|follow[ -]?up"#
            + #"|skills? test|upload|submit|complete (your|the|a)|send (us|me|your)|review your"#
            + #"|interview\w*|recruiters?|appointment|please|respond|rsvp|job offer|schedule a call|can you)\b"#)

    private static func words(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace) }

    private static func joins(_ left: Character?, _ right: Character?) -> Bool {
        [left, right].allSatisfy { $0.map { $0.isLetter || $0.isNumber } ?? false }
    }

    private static func phrases(in run: [Substring]) -> [String] {
        let run = run.prefix(16)
        return run.indices.flatMap { start in
            run.indices.dropFirst(start + 1).map { end in trimmed(run[start...end].joined(separator: " ")) }
        }
    }

    private static func trimmed(_ phrase: String) -> String {
        phrase.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters).union(.symbols))
    }

    private static func varies(_ word: Substring) -> Bool {
        if word.contains(where: \.isNumber) { return true }
        let name = word.trimmingCharacters(in: .punctuationCharacters)
        return calendarNames.contains(folded(name))
    }

    private static let calendarNames: Set<String> = {
        let names = [Locale(identifier: "en_US_POSIX"), .current].flatMap { locale in
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            return calendar.monthSymbols + calendar.shortMonthSymbols + calendar.weekdaySymbols
                + calendar.shortWeekdaySymbols
        }
        return Set(names.map(folded))
    }()
}
