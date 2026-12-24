import Foundation

protocol JevTransport: Sendable {
    func execute(_ request: URLRequest) async throws -> (Data, Int)
}

final class JevHTTP: JevTransport {
    private let session: URLSession

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
            newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 4
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func execute(_ request: URLRequest) async throws -> (Data, Int) {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw FocusFailure.invalid }
        guard http.statusCode == 200 else { return (Data(), http.statusCode) }
        guard http.mimeType == "application/json" else { throw FocusFailure.invalid }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 32 * 1024 else { throw FocusFailure.invalid }
            data.append(byte)
        }
        return (data, http.statusCode)
    }
}
