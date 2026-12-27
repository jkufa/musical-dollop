import Foundation

struct ImageCache: Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let name: String
        let bytes: Int
        let stored: Date
    }

    private let limits: CacheLimits
    private var entries: [String: Entry] = [:]
    private(set) var arrivals: [String] = []
    private(set) var bytes = 0

    init(limits: CacheLimits, restoring saved: [Entry] = [], at date: Date = .now) {
        self.limits = limits
        for entry in saved where isCurrent(entry, at: date) && entry.bytes >= 0 { insert(entry) }
    }

    var saved: [Entry] { arrivals.compactMap { entries[$0] } }

    func contains(_ name: String, at date: Date) -> Bool {
        entries[name].map { isCurrent($0, at: date) } ?? false
    }

    mutating func store(_ bytes: Int, for name: String, at date: Date) {
        remove(name)
        removeExpired(at: date)
        insert(Entry(name: name, bytes: bytes, stored: date))
    }

    mutating func removeExpired(at date: Date) {
        entries.values.filter { !isCurrent($0, at: date) }.map(\.name).forEach { remove($0) }
    }

    mutating func removeAll() {
        self = ImageCache(limits: limits)
    }

    private mutating func insert(_ entry: Entry) {
        guard entries[entry.name] == nil, entry.bytes <= limits.bytes, limits.entries > 0 else { return }
        while bytes + entry.bytes > limits.bytes || entries.count >= limits.entries, let oldest = arrivals.first {
            remove(oldest)
        }
        entries[entry.name] = entry
        arrivals.append(entry.name)
        bytes += entry.bytes
    }

    private func isCurrent(_ entry: Entry, at date: Date) -> Bool {
        date.timeIntervalSince(entry.stored) < limits.lifetime
    }

    private mutating func remove(_ name: String) {
        guard let entry = entries.removeValue(forKey: name) else { return }
        bytes -= entry.bytes
        arrivals.removeAll { $0 == name }
    }
}
