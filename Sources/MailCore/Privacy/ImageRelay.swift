import Foundation

public enum RelayReply: Equatable, Sendable {
    case image(Data)
    case refused
}

public enum ImageRelayError: Error {
    case unsent
}

public protocol ImageRelay: Sendable {
    func carries(_ image: RemoteImage) -> Bool
    func request(_ image: RemoteImage?, at date: Date) async throws -> RelayReply
}

public struct FetchSchedule: Sendable {
    public let delay: ClosedRange<Duration>
    public let spacing: ClosedRange<Duration>
    public let roundSize: Int
    public let pendingLimit: Int
    public let retries: [Duration]

    public init(
        delay: ClosedRange<Duration> = .seconds(60)...(.seconds(1_800)),
        spacing: ClosedRange<Duration> = .seconds(5)...(.seconds(60)), roundSize: Int = 4, pendingLimit: Int = 512,
        retries: [Duration] = [.seconds(900), .seconds(3_600), .seconds(21_600)]
    ) {
        self.delay = delay
        self.spacing = spacing
        self.roundSize = max(1, roundSize)
        self.pendingLimit = max(64, pendingLimit)
        self.retries = retries
    }
}

public struct CacheLimits: Sendable {
    public var bytes: Int
    public var entries: Int
    public var lifetime: TimeInterval

    public init(bytes: Int = 128_000_000, entries: Int = 2_048, lifetime: TimeInterval = 30 * 86_400) {
        self.bytes = bytes
        self.entries = entries
        self.lifetime = lifetime
    }
}

public protocol ImageCacheSecrets: Sendable {
    func load(_ account: String) async throws -> Data?
    func store(_ secret: Data, for account: String) async throws
    func forget(_ account: String) async throws
}
