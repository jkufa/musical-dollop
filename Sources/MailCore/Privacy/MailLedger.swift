import Foundation

struct MailLedger: Codable, Sendable {
    enum Standing: Sendable {
        case started
        case retrying
        case finished
        case skipped
    }

    struct Arrival: Sendable {
        let token: String
        let date: Date?
        var oldest: Date?
        var hasMarkup = true
    }

    private struct Record: Codable, Sendable {
        var seen: Date
        var sent: Date?
        var isSkipped = false
        var wanted: Set<String> = []
    }

    private struct Wait: Codable, Sendable {
        let failures: Int
        let until: Date
    }

    private struct Hold: Codable, Sendable {
        var sent: Date
        let seen: Date
    }

    private struct Usage: Sendable {
        var mail: Int
        var images: Int
    }

    private static let memory: TimeInterval = 45 * 86_400
    private static let limit = 8_192
    private static let recordLimit = 3 * limit
    private static let imageLimit = 32_768
    private static let day: TimeInterval = 86_400
    private static let patience = 3 * day
    private var earliest: Date?
    private var forgotten: Date?
    private var holds: [Hold] = []
    private var records: [String: Record] = [:] { didSet { usage = nil } }
    private var asked: [String: Date] = [:]
    private var waits: [String: Wait] = [:]
    private var queued: Set<String> = []
    private var flights: [String: Set<String>] = [:] { didSet { usage = nil } }
    private var usage: Usage?

    private enum CodingKeys: CodingKey {
        case records, earliest, forgotten, holds, asked, waits
    }

    static func recovering(after covered: Date? = nil, at date: Date) -> MailLedger {
        var ledger = MailLedger()
        ledger.forgotten = max(date, floor(covered ?? date, at: date))
        return ledger
    }

    private static func floor(_ moment: Date, at date: Date) -> Date { moment > date + day ? date : moment }

    mutating func reopen() {
        giveUp(Set(asked.keys))
    }

    var pendingCount: Int { queued.count + flights.count }

    func isPending(_ name: String) -> Bool { isPending(mark: Self.mark(name)) }

    private func isPending(mark: String) -> Bool { queued.contains(mark) || flights[mark] != nil }

    func isReady(_ name: String, at date: Date) -> Bool { isReady(mark: Self.mark(name), at: date) }

    private func isReady(mark: String, at date: Date) -> Bool {
        !isPending(mark: mark) && !wasAsked(mark, by: date) && waits[mark].map { $0.until <= date } ?? true
    }

    private func wasAsked(_ mark: String, by date: Date) -> Bool {
        asked[mark].map { abs(date.timeIntervalSince($0)) <= Self.day } ?? false
    }

    func standing(of mail: Arrival) -> Standing? {
        guard let record = records[mail.token] else {
            return isForgotten(mail) || predatesStart(mail) ? .skipped : nil
        }
        if record.isSkipped { return .skipped }
        if record.wanted.contains(where: { waits[$0] != nil }) { return .retrying }
        return isFinished(mail.token) ? .finished : .started
    }

    private func isFinished(_ token: String) -> Bool {
        records[token]?.wanted.isEmpty ?? true && !flights.values.contains { $0.contains(token) }
    }

    func isDue(_ mail: Arrival, at date: Date) -> Bool {
        guard mail.date.map({ $0 <= date }) ?? true else { return false }
        guard let record = records[mail.token] else { return standing(of: mail) == nil }
        return record.wanted.contains { isReady(mark: $0, at: date) }
    }

    mutating func start(after mail: [Arrival], since moment: Date, at date: Date) {
        earliest = Self.floor(moment, at: date)
        for item in mail where !isCovered(item) && standing(of: item) != .finished { skip(item, at: date) }
        _ = forget(except: mail, at: date)
    }

    mutating func see(_ mail: [Arrival], at date: Date) -> Bool {
        let clockMovedBack = earliest.map { $0 > date + Self.day } ?? false
        if clockMovedBack { earliest = date }
        let old = mail.filter { records[$0.token] == nil && !isCovered($0) && standing(of: $0) == .skipped }
        for item in old { skip(item, at: date) }
        let stale = mail.map(\.token).filter { token in
            records[token].map { abs(date.timeIntervalSince($0.seen)) > Self.day } ?? false
        }
        for token in stale { records[token]?.seen = date }
        let redated = mail.filter { item in
            records[item.token].map { $0.sent ?? .distantPast < item.date ?? .distantPast } ?? false
        }
        for item in redated { records[item.token]?.sent = item.date }
        let left = records.filter { token, record in
            abs(date.timeIntervalSince(record.seen)) > Self.patience && !isFinished(token)
        }
        for token in left.keys { finish(token) }
        let hasTidied = tidy(at: date)
        let forgot = forget(except: mail, at: date)
        return clockMovedBack || !old.isEmpty || !stale.isEmpty || !redated.isEmpty || !left.isEmpty || hasTidied
            || forgot
    }

    private mutating func tidy(at date: Date) -> Bool {
        let past = asked.keys.filter { flights[$0] == nil && !wasAsked($0, by: date) }
        for mark in past { asked[mark] = nil }
        let distant = Set(waits.filter { flights[$0.key] == nil && $0.value.until > date + 2 * Self.day }.keys)
        giveUp(distant)
        let wanted = records.values.reduce(into: Set(flights.keys)) { $0.formUnion($1.wanted) }
        let unwanted = waits.filter { !wanted.contains($0.key) && $0.value.until <= date }.keys
        for mark in unwanted { waits[mark] = nil }
        return !past.isEmpty || !distant.isEmpty || !unwanted.isEmpty
    }

    private mutating func forget(except mail: [Arrival], at date: Date) -> Bool {
        let present = Set(mail.map(\.token))
        let held = oldestHeld(in: mail, at: date)
        func isBeforeHeldMail(_ record: Record) -> Bool {
            held.map { record.sent ?? .distantPast < $0 } ?? true
        }
        let expired = records.filter { token, record in
            !present.contains(token) && date.timeIntervalSince(record.seen) >= Self.memory
                && record.sent.map { $0 <= date } ?? true && isBeforeHeldMail(record)
        }
        for token in expired.keys { records[token] = nil }
        let surplus = records.count - Self.limit
        let done = surplus > 0 ? records.filter { isFinished($0.key) && isBeforeHeldMail($0.value) } : [:]
        let excess = done.sorted { $0.value.sent ?? .distantPast < $1.value.sent ?? .distantPast }.prefix(
            max(0, surplus))
        for record in excess { records[record.key] = nil }
        let dropped = (Array(expired.values) + excess.map(\.value)).map { $0.sent ?? .distantPast }
        guard !dropped.isEmpty else { return false }
        forgotten = dropped.filter { $0 <= date + Self.day }.reduce(forgotten ?? .distantPast, max)
        return true
    }

    private func oldestHeld(in mail: [Arrival], at date: Date) -> Date? {
        guard records.count < Self.recordLimit else { return nil }
        let waiting = mail.filter { $0.hasMarkup && standing(of: $0) == nil }.map(\.start)
        return (waiting + currentHolds(at: date).map(\.sent)).min()
    }

    private func currentHolds(at date: Date) -> [Hold] {
        holds.filter { abs(date.timeIntervalSince($0.seen)) <= Self.patience + Self.day }
    }

    mutating func holdBack(_ mail: Arrival, at date: Date) -> Bool {
        let sent = mail.start
        let current = currentHolds(at: date)
        guard let today = current.firstIndex(where: { abs(date.timeIntervalSince($0.seen)) <= Self.day }) else {
            holds = current + [Hold(sent: sent, seen: date)]
            return true
        }
        guard sent < current[today].sent else { return false }
        holds = current
        holds[today].sent = sent
        return true
    }

    private func isForgotten(_ mail: Arrival) -> Bool { forgotten.map { mail.start <= $0 } ?? false }

    private func isCovered(_ mail: Arrival) -> Bool { forgotten.map { mail.date ?? .distantPast <= $0 } ?? false }

    private func predatesStart(_ mail: Arrival) -> Bool { earliest.map { mail.start <= $0 } ?? false }

    private mutating func skip(_ mail: Arrival, at date: Date) {
        finish(mail.token)
        records[mail.token] = Record(seen: date, sent: records[mail.token]?.sent ?? mail.date, isSkipped: true)
    }

    private mutating func finish(_ token: String) {
        records[token]?.wanted = []
        for mark in flights.keys { flights[mark]?.remove(token) }
    }

    mutating func hasRoom(for count: Int = 1) -> Bool {
        let usage = usage ?? measured()
        self.usage = usage
        return records.count < Self.recordLimit && usage.mail < Self.limit && usage.images + count <= Self.imageLimit
            && asked.count + usage.images + count <= 2 * Self.imageLimit
    }

    private func measured() -> Usage {
        let flying = flights.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        return Usage(
            mail: records.count { !$0.value.wanted.isEmpty || flying.contains($0.key) },
            images: records.values.reduce(flights.values.reduce(0) { $0 + $1.count }) { $0 + $1.wanted.count })
    }

    @discardableResult
    mutating func admit(_ mail: Arrival, wanting names: some Sequence<String>, at date: Date) -> Bool {
        guard isDue(mail, at: date) else { return false }
        let marks = Set(names.map(Self.mark))
        if let record = records[mail.token] {
            records[mail.token]?.wanted.formIntersection(marks)
            return !record.wanted.isSubset(of: marks)
        }
        let wanted = marks.filter { flights[$0] != nil || !wasAsked($0, by: date) }
        guard hasRoom(for: wanted.count) else { return holdBack(mail, at: date) }
        for mark in wanted where flights[mark] == nil { asked[mark] = nil }
        let before = usage
        records[mail.token] = Record(seen: date, sent: mail.date, wanted: wanted)
        usage = before.map { Usage(mail: $0.mail + (wanted.isEmpty ? 0 : 1), images: $0.images + wanted.count) }
        return true
    }

    func wants(_ name: String, for mail: Arrival) -> Bool {
        records[mail.token]?.wanted.contains(Self.mark(name)) ?? false
    }

    mutating func queue(_ names: some Sequence<String>) { queued.formUnion(names.map(Self.mark)) }

    mutating func clearQueue() { queued = [] }

    mutating func claim(_ names: Set<String>, at date: Date) {
        let marks = Set(names.map(Self.mark))
        for mark in marks { (flights[mark], asked[mark]) = ([], date) }
        for (token, record) in records {
            for mark in record.wanted.intersection(marks) { flights[mark]?.insert(token) }
        }
        remove(marks)
        queued.subtract(marks)
    }

    mutating func unclaim(_ names: Set<String>) {
        for mark in names.map(Self.mark) { giveBack(mark) }
    }

    private mutating func giveBack(_ mark: String) {
        for token in flights.removeValue(forKey: mark) ?? [] { records[token]?.wanted.insert(mark) }
        asked[mark] = nil
    }

    private mutating func giveUp(_ marks: Set<String>) {
        remove(marks)
        for mark in marks { (flights[mark], waits[mark]) = (nil, nil) }
    }

    private mutating func remove(_ marks: Set<String>) {
        guard !marks.isEmpty else { return }
        for token in records.filter({ !$0.value.wanted.isDisjoint(with: marks) }).keys {
            records[token]?.wanted.subtract(marks)
        }
    }

    mutating func resolve(_ name: String, as outcome: FetchOutcome, at date: Date, retries: [Duration]) {
        let mark = Self.mark(name)
        let failures = waits[mark]?.failures ?? 0
        if outcome == .unsent { giveBack(mark) }
        if outcome == .unsent, failures < retries.count {
            waits[mark] = Wait(failures: failures + 1, until: date + min(retries[failures] / .seconds(1), Self.day))
        } else {
            giveUp([mark])
        }
        if case .stored = outcome { asked[mark] = nil }
    }

    private static func mark(_ name: String) -> String { String(name.prefix(16)) }
}

extension MailLedger.Arrival {
    fileprivate var start: Date { oldest ?? date ?? .distantPast }
}
