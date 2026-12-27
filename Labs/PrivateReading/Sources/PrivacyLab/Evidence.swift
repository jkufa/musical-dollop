import Foundation
import PrivateReading

nonisolated struct Ledger: Codable, Sendable {
    var relay: [Sighting] = []
    var gateway: [Sighting] = []
    var sender: [Sighting] = []
    var connections = [0, 0, 0]

    var counts: [Int] { [relay.count, gateway.count, sender.count] }

    subscript(party: Party) -> [Sighting] {
        switch party {
        case .relay: relay
        case .gateway: gateway
        case .sender: sender
        }
    }

    func since(_ earlier: Ledger) -> Ledger {
        Ledger(
            relay: Array(relay.dropFirst(earlier.relay.count)),
            gateway: Array(gateway.dropFirst(earlier.gateway.count)),
            sender: Array(sender.dropFirst(earlier.sender.count)),
            connections: zip(connections, earlier.connections).map(-))
    }

    func shape(ignoring personal: [String]) -> [String] {
        func neutral(_ value: String) -> String {
            personal.reduce(value) { $0.replacing($1, with: "…") }
        }
        func line(_ item: Sighting) -> String {
            let headers = item.headers.map { "\($0.key)=\($0.value)" }.sorted()
            let inner = item.decrypted.map { opened in
                let sealed = opened.headers.map { $0.key == "date" ? "date" : "\($0.key)=\($0.value)" }.sorted()
                return "\(opened.authority)\(opened.path) \(opened.outcome) \(sealed)"
            }
            let size = "\(item.body.count)>\(item.responseStatus):\(item.responseBytes)"
            return neutral("\(item.party) \(item.method) \(item.target) \(size) \(inner ?? "") \(headers)")
        }
        return (relay + gateway + sender).map(line).sorted()
    }
}

extension Sighting {
    nonisolated var hasOnlyFixedHeaders: Bool {
        let fixed = [
            "accept": Envelope.responseType, "accept-encoding": "gzip, deflate", "accept-language": "en",
            "connection": "keep-alive", "content-length": "\(body.count)", "content-type": Envelope.requestType,
            "host": "[::1]:\(listener)", "user-agent": "Delight",
        ]
        return method == "POST" && target == "/relay" && headers == fixed
    }

    nonisolated func exposes(_ secret: String) -> Bool {
        let inner = decrypted.map { [$0.authority, $0.path] + $0.headers.flatMap { [$0.key, $0.value] } } ?? []
        let texts = [peer, target] + headers.flatMap { [$0.key, $0.value] } + inner
        let secret = secret.lowercased()
        return body.range(of: Data(secret.utf8)) != nil
            || texts.contains { text in
                [text, text.removingPercentEncoding ?? text].contains { $0.lowercased().contains(secret) }
            }
    }
}

nonisolated struct RunningLedger: Sendable {
    static let limit = 60
    private(set) var recent = Ledger()
    private(set) var counts = Ledger().counts

    mutating func add(_ new: Ledger) {
        counts = zip(counts, new.counts).map(+)
        recent = Ledger(
            relay: (recent.relay + new.relay).suffix(Self.limit),
            gateway: (recent.gateway + new.gateway).suffix(Self.limit),
            sender: (recent.sender + new.sender).suffix(Self.limit))
    }
}

nonisolated struct Check: Codable, Sendable {
    let claim: String
    let passed: Bool
    let evidence: String
}

nonisolated struct Exposure: Codable, Sendable {
    let fact: String
    let relay: Bool
    let gateway: Bool
    let sender: Bool
    let direct: Bool

    init(_ fact: String, _ secret: String, ledger: Ledger, direct: [Sighting]) {
        self.init(fact, ledger: ledger, direct: direct) { $0.exposes(secret) }
    }

    init(_ fact: String, ledger: Ledger, direct: [Sighting], where reveals: (Sighting) -> Bool) {
        self.fact = fact
        relay = ledger.relay.contains(where: reveals)
        gateway = ledger.gateway.contains(where: reveals)
        sender = ledger.sender.contains(where: reveals)
        self.direct = direct.contains(where: reveals)
    }

    var flags: [Bool] { [relay, gateway, sender, direct] }
}

nonisolated struct Report: Codable, Sendable {
    let checks: [Check]
    let exposures: [Exposure]
    let background: Ledger
    let direct: [Sighting]

    var passed: Bool { checks.allSatisfy(\.passed) }

    var json: Data {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(self)
        }
    }

    var text: String {
        let width = exposures.map(\.fact.count).max() ?? 0
        func row(_ title: String, _ cells: [String]) -> String {
            title.padding(toLength: width + 2, withPad: " ", startingAt: 0)
                + cells.map { $0.padding(toLength: 13, withPad: " ", startingAt: 0) }.joined()
        }
        let matrix =
            [row("", ["Relay", "Gateway", "Sender", "Direct load"])]
            + exposures.map { row($0.fact, $0.flags.map { $0 ? "learns" : "–" }) }
        let sample = Party.allCases.flatMap { party in
            ["\n\(party.rawValue.capitalized)"] + background[party].prefix(4).map { "  \(Self.describe($0))" }
        }
        let results = checks.map { "\($0.passed ? "ok  " : "FAIL") \($0.claim)\n       \($0.evidence)" }
        let failures = checks.count { !$0.passed }
        let verdict =
            failures == 0 ? "All \(checks.count) checks passed." : "\(failures) of \(checks.count) checks failed."
        return """
            Private reading, local proof of concept
            Synthetic mail and loopback services only. Loopback HTTP stands in for HTTPS.

            WHO LEARNS WHAT
            \(matrix.joined(separator: "\n"))

            WHAT EACH PROCESS RECEIVED FOR ONE MAILBOX
            \(sample.joined(separator: "\n"))

            CHECKS
            \(results.joined(separator: "\n"))

            \(verdict)

            """
    }

    static func describe(_ item: Sighting) -> String {
        let peer = "from \(item.peer)"
        guard item.party != .sender else { return "\(peer)  GET \(item.headers["host"] ?? "")\(item.target)" }
        guard let inner = item.decrypted else {
            return "\(peer)  \(item.body.count) sealed bytes in, \(item.responseBytes) out"
        }
        return "\(peer)  \(inner.outcome) \(inner.authority)\(inner.path)"
    }
}
