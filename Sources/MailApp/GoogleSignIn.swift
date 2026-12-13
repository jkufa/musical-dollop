import AppKit
import MailCore
import Network

@MainActor
enum GoogleSignIn {
    static func connect(clientFile: URL) async throws -> GmailCredentials {
        let grant = try await loadGrant(clientFile)
        let callback = try GoogleCallback(grant: grant)
        let (code, port) = try await callback.authorize()
        try Task.checkCancellation()
        return try await grant.exchange(code: code, port: port)
    }

    @concurrent
    private static func loadGrant(_ url: URL) async throws -> GmailAuthorization {
        guard url.isFileURL else { throw ProviderError.configuration }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            values.isRegularFile == true, let size = values.fileSize, size <= 65_536,
            let data = try? Data(contentsOf: url), data.count <= 65_536
        else { throw ProviderError.configuration }
        return try GmailAuthorization(configuration: data)
    }
}

@MainActor
final class GoogleCallback {
    private let grant: GmailAuthorization
    private let open: @MainActor (URL) -> Bool
    private let listener: NWListener
    private var pending: CheckedContinuation<(String, UInt16), any Error>?
    private var timeout: Task<Void, Never>?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var port: UInt16 = 0

    init(grant: GmailAuthorization, open: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) throws {
        self.grant = grant
        self.open = open
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { throw GmailError.browser }
        self.listener = listener
    }

    func authorize() async throws -> (String, UInt16) {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                listener.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor in self?.update(state) }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor in self?.accept(connection) }
                }
                timeout = Task {
                    do { try await Task.sleep(for: .seconds(300)) } catch { return }
                    finish(.failure(.timedOut))
                }
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(.cancelled)) }
        }
    }

    private func update(_ state: NWListener.State) {
        guard pending != nil else { return }
        switch state {
        case .ready:
            guard port == 0 else { return }
            guard let bound = listener.port?.rawValue, let url = try? grant.authorizationURL(port: bound),
                open(url)
            else {
                finish(.failure(.browser))
                return
            }
            port = bound
        case .failed, .cancelled: finish(.failure(.browser))
        default: break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard pending != nil, connections.count < 8 else {
            connection.cancel()
            return
        }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .main)
        receive(connection, prefix: Data())
    }

    private func receive(_ connection: NWConnection, prefix: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192 - prefix.count) {
            [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.pending != nil else { return }
                let request = prefix + (data ?? Data())
                if let headers = request.range(of: Data("\r\n\r\n".utf8)) {
                    let text = String(data: request[..<headers.lowerBound], encoding: .utf8) ?? ""
                    self.respond(connection, result: Self.parse(text, port: self.port, state: self.grant.state))
                } else if complete || error != nil || request.count >= 8192 {
                    self.connections.removeValue(forKey: ObjectIdentifier(connection))
                    connection.cancel()
                } else {
                    self.receive(connection, prefix: request)
                }
            }
        }
    }

    static func parse(_ request: String, port: UInt16, state: String) -> Result<String, GmailError>? {
        let lines = request.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/?"),
            hosts.map({ $0.lowercased() }) == ["host: 127.0.0.1:\(port)"],
            let items = URLComponents(string: String(parts[1]))?.queryItems
        else { return nil }
        let states = items.filter { $0.name == "state" }
        guard states.count == 1, states.first?.value == state else { return nil }
        let codes = items.filter { $0.name == "code" }
        let errors = items.filter { $0.name == "error" }
        if !errors.isEmpty {
            guard errors.count == 1, codes.isEmpty, let error = errors.first?.value else { return nil }
            return .failure(.authorization(error))
        }
        guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else { return nil }
        return .success(code)
    }

    private func respond(_ connection: NWConnection, result: Result<String, GmailError>?) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        let status = result == nil ? "400 Bad Request" : "200 OK"
        let body = result == nil ? "Invalid request." : "Return to Delight Mail to finish signing in."
        let response =
            "HTTP/1.1 " + status + "\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n"
            + "Content-Length: \(body.utf8.count)\r\n\r\n" + body
        connection.send(
            content: Data(response.utf8),
            completion: .contentProcessed { _ in connection.cancel() })
        if let result { finish(result) }
    }

    private func finish(_ result: Result<String, GmailError>) {
        guard let pending else { return }
        self.pending = nil
        timeout?.cancel()
        timeout = nil
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        switch result {
        case .success(let code): pending.resume(returning: (code, port))
        case .failure(let error): pending.resume(throwing: error)
        }
    }
}
