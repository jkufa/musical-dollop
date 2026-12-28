import Foundation

public enum RelayError: Error, Equatable {
    case refused
    case unexpectedResponse
}

public final class RelayClient: NSObject, Sendable {
    private let session: URLSession
    private let relay: URL

    public init(relay: URL) {
        self.relay = relay
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpAdditionalHeaders = [
            "Accept": Envelope.responseType, "Accept-Language": "en", "User-Agent": "Delight",
        ]
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func send(_ body: Data) async throws -> Data {
        var request = URLRequest(url: relay)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(Envelope.requestType, forHTTPHeaderField: "Content-Type")
        let (bytes, response) = try await session.bytes(for: request, delegate: self)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw RelayError.refused
        }
        let length = Int(response.expectedContentLength)
        guard response.mimeType == Envelope.responseType, Envelope.sealedResponseLengths.contains(length) else {
            throw RelayError.unexpectedResponse
        }
        var data = Data(capacity: length)
        for try await byte in bytes {
            guard data.count < length else { throw RelayError.unexpectedResponse }
            data.append(byte)
        }
        return data
    }
}

extension RelayClient: URLSessionTaskDelegate {
    public func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
