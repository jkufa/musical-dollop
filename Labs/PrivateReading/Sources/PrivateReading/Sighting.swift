import Foundation

public enum Party: String, Codable, CaseIterable, Sendable {
    case relay
    case gateway
    case sender
}

public struct Sighting: Codable, Equatable, Sendable {
    public let party: Party
    public let date: Date
    public let listener: Int
    public let peer: String
    public let method: String
    public let target: String
    public let headers: [String: String]
    public let body: Data
    public let responseStatus: Int
    public let responseBytes: Int
    public let decrypted: Decrypted?

    public struct Decrypted: Codable, Equatable, Sendable {
        public let authority: String
        public let path: String
        public let headers: [String: String]
        public let outcome: String

        public init(authority: String, path: String, headers: [String: String], outcome: String) {
            self.authority = authority
            self.path = path
            self.headers = headers
            self.outcome = outcome
        }
    }

    public init(
        party: Party, date: Date, listener: Int, peer: String, method: String, target: String,
        headers: [String: String], body: Data, responseStatus: Int, responseBytes: Int, decrypted: Decrypted? = nil
    ) {
        self.party = party
        self.date = date
        self.listener = listener
        self.peer = peer
        self.method = method
        self.target = target
        self.headers = headers
        self.body = body
        self.responseStatus = responseStatus
        self.responseBytes = responseBytes
        self.decrypted = decrypted
    }
}

public enum ServiceEvent: Codable, Equatable, Sendable {
    case ready(ports: [Int], keyConfiguration: Data?)
    case connected
    case observed(Sighting)
    case flushed(Int)
}

public enum Cover {
    public static let authority = "cover.invalid"
    public static let path = "/"
}
