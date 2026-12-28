import Foundation
import MailCore
import Synchronization

final class HeldRelay: ImageRelay {
    private struct Hold: Sendable {
        let opened: Task<Void, Never>
        let opener: AsyncStream<Void>.Continuation
        let arrivals: AsyncStream<RemoteImage?>
        let arrived: AsyncStream<RemoteImage?>.Continuation

        init() {
            let (gate, opener) = AsyncStream<Void>.makeStream()
            opened = Task { _ = await gate.first { true } }
            self.opener = opener
            (arrivals, arrived) = AsyncStream<RemoteImage?>.makeStream()
        }
    }

    private let relay: any ImageRelay
    private let current = Mutex<Hold?>(nil)

    init(_ relay: any ImageRelay) { self.relay = relay }

    func carries(_ image: RemoteImage) -> Bool { relay.carries(image) }

    func request(_ image: RemoteImage?, at date: Date) async throws -> RelayReply {
        if let hold = current.withLock(\.self) {
            hold.arrived.yield(image)
            await hold.opened.value
            try Task.checkCancellation()
        }
        return try await relay.request(image, at: date)
    }

    func hold() { current.withLock { $0 = Hold() } }

    func held(_ count: Int) async -> [RemoteImage?] {
        guard let hold = current.withLock(\.self) else { return [] }
        return await hold.arrivals.prefix(count).reduce(into: []) { $0.append($1) }
    }

    func release() {
        let hold = current.withLock { current in
            defer { current = nil }
            return current
        }
        hold?.opener.finish()
    }
}
