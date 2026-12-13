import Foundation
import MailCurl
import Network
import Synchronization

public actor ICloudClient: MailProviderClient {
    private let submissions: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var cachedBodies: [String: Data] = [:]
    private let address: String
    private let password: String

    public init(address: String, password: String) {
        self.address = address
        self.password = password
    }

    public func inbox(limit: Int) async throws -> [RemoteMessage] {
        try validateAccount()
        guard limit > 0 else { return [] }
        try Task.checkCancellation()
        let channel = ICloudTLS()
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            channel.cancel()
        }
        defer {
            deadline.cancel()
            channel.cancel()
        }
        return try await withTaskCancellationHandler {
            var session = ICloudSession(channel: channel, cachedBodies: cachedBodies)
            let messages = try await session.inbox(address: address, password: password, limit: min(limit, 50))
            cachedBodies = session.fetchedBodies
            return messages
        } onCancel: {
            channel.cancel()
        }
    }

    public func submit(_ mail: OutgoingMail) async throws {
        try await submit(mail, alias: nil)
    }

    public func submit(_ mail: OutgoingMail, alias: String?) async throws {
        try validateAccount()
        try Self.validate(mail, address: address, alias: alias)
        try Task.checkCancellation()
        let cancelled = Mutex(false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, any Error>) in
                submissions.addOperation { [address, password] in
                    guard !cancelled.withLock({ $0 }) else {
                        completion.resume(throwing: ProviderError.cancelled)
                        return
                    }
                    let recipients = mail.recipients.joined(separator: "\n")
                    let result = mail.raw.withUnsafeBytes { bytes in
                        MailSubmitICloud(address, password, mail.from, recipients, bytes.baseAddress, bytes.count)
                    }
                    completion.resume(with: Result { try Self.checkSubmission(result) })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private func validateAccount() throws {
        guard Self.isMailbox(address), let domain = address.lowercased().split(separator: "@").last,
            ["icloud.com", "me.com", "mac.com"].contains(domain)
        else { throw ProviderError.invalidAddress }
        guard !password.isEmpty, password.utf8.count <= 256, password.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ProviderError.authentication }
    }

    private static func isMailbox(_ value: String) -> Bool {
        guard value.utf8.count <= 254, value.utf8.allSatisfy({ (33...126).contains($0) }),
            !value.contains(where: { "<>,;:\\\"()".contains($0) })
        else { return false }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty }
    }

    static func validate(_ mail: OutgoingMail, address: String, alias: String? = nil) throws {
        let identity = MailIdentity(provider: .iCloud, address: address)
        guard identity.permits(mail.from, alias: alias), !mail.recipients.isEmpty,
            mail.recipients.allSatisfy(isMailbox)
        else { throw ProviderError.invalidAddress }
        guard !mail.raw.isEmpty, mail.raw.count <= 12_000_000,
            let end = mail.raw.range(of: Data("\r\n\r\n".utf8)),
            let headers = String(data: mail.raw[..<end.lowerBound], encoding: .utf8),
            let fields = try? WireHeaders(headers.replacingOccurrences(of: "\r\n", with: "\n") + "\n\n"),
            fields["from"].lowercased() == mail.from.lowercased(), fields.values["bcc"] == nil
        else { throw ProviderError.malformed }
    }

    static func checkSubmission(_ result: MailSMTPResult) throws {
        switch result {
        case MailSMTPAccepted: return
        case MailSMTPAuthentication: throw ProviderError.authentication
        case MailSMTPRefused: throw ProviderError.refused
        case MailSMTPOffline: throw ProviderError.offline
        default: throw ProviderError.uncertain
        }
    }
}

protocol ICloudChannel: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> Data
}

private final class ICloudTLS: ICloudChannel {
    private let connection: NWConnection

    init() {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        connection = NWConnection(host: "imap.mail.me.com", port: 993, using: parameters)
        connection.start(queue: .global(qos: .utility))
    }

    func cancel() {
        connection.forceCancel()
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if error != nil {
                        continuation.resume(throwing: ProviderError.offline)
                    } else {
                        continuation.resume()
                    }
                })
        }
    }

    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                guard error == nil, let data, !data.isEmpty else {
                    continuation.resume(throwing: ProviderError.offline)
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }
}
