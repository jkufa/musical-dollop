import Foundation

protocol GmailTransport: Sendable {
    func execute(_ request: URLRequest) async throws -> (Data, Int)
}

struct GmailHTTP: GmailTransport {
    static let shared = GmailHTTP()
    private let session: URLSession

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
            newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    func execute(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ProviderError.offline }
            return (data, http.statusCode)
        } catch {
            if Task.isCancelled { throw ProviderError.cancelled }
            throw GmailError.network
        }
    }
}

struct GmailAPI: Sendable {
    let token: String
    let transport: any GmailTransport

    private func request(_ path: String, query: [URLQueryItem]) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "gmail.googleapis.com"
        components.path = "/gmail/v1/users/me/" + path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw ProviderError.configuration }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Response {
        try Task.checkCancellation()
        let (data, status) = try await transport.execute(request(path, query: query))
        let step: GmailError = path == "profile" ? .profile : .inbox
        if status == 404 && (path.hasPrefix("threads/") || path.hasPrefix("messages/")) {
            throw ProviderError.refused
        }
        guard status == 200 else { throw GmailError.api(data, status: status, fallback: step) }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw step }
        return response
    }

    func submit(_ mail: OutgoingMail) async throws {
        struct Submission: Encodable {
            let raw: String
            let threadId: String?
        }
        struct Receipt: Decodable { let id: String }
        var request = try request("messages/send", query: [])
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(Submission(raw: mail.raw.gmailBase64, threadId: mail.threadID))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try Task.checkCancellation()
        let result: (Data, Int)
        do {
            result = try await transport.execute(request)
        } catch {
            throw ProviderError.uncertain
        }
        switch result.1 {
        case 200...299:
            guard let receipt = try? JSONDecoder().decode(Receipt.self, from: result.0), !receipt.id.isEmpty else {
                throw ProviderError.uncertain
            }
        case 401, 403, 429: throw GmailError.api(result.0, status: result.1, fallback: .send)
        case 400, 404, 413: throw ProviderError.refused
        default: throw ProviderError.uncertain
        }
    }
}
