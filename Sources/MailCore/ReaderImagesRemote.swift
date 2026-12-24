import Foundation
import MailCurl
import Synchronization

extension ReaderImages {
    static func remoteURL(_ source: String) -> String? {
        guard let url = ReaderLink.destination(source), url.scheme?.lowercased() == "https",
            url.port == nil || url.port == 443, let host = url.host(percentEncoded: false)?.lowercased()
        else { return nil }
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        guard !name.hasSuffix(".local"), !name.hasSuffix(".localhost"), !name.hasSuffix(".home.arpa"),
            name != "home.arpa", MailImageAllowsHost(name)
        else { return nil }
        return url.absoluteString
    }

    private static let connections: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = parallelRequests
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func fetchRemote(_ url: String, limit: Int, deadline: ContinuousClock.Instant) async -> Response {
        let cancelled = Mutex(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                connections.addOperation {
                    let time = ContinuousClock.now.duration(to: deadline).components
                    let timeout = min(8_000, Int(time.seconds * 1_000 + time.attoseconds / 1_000_000_000_000_000))
                    var data = Data()
                    let status = MailFetchImage(url, limit, timeout) { bytes, count in
                        guard !cancelled.withLock({ $0 }), ContinuousClock.now < deadline else { return false }
                        if let bytes { data.append(bytes, count: count) }
                        return true
                    }
                    continuation.resume(returning: Response(status: status, data: data))
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}
