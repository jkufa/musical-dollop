import CryptoKit
import Foundation

public struct ScheduledDraft: Codable, Equatable, Sendable {
    public let sender: String
    public let recipients: [String]
    public let subject: String
    public let text: String

    public init(sender: String, recipients: [String], subject: String, text: String) {
        self.sender = sender
        self.recipients = recipients
        self.subject = subject
        self.text = text
    }
}

public struct SealedSend: Codable, Equatable, Sendable {
    public let id: UUID
    public let release: Date
    public let cancellation: Data
    public let encapsulatedKey: Data
    public let ciphertext: Data

    package init(id: UUID, release: Date, cancellation: Data, encapsulatedKey: Data, ciphertext: Data) {
        self.id = id
        self.release = release
        self.cancellation = cancellation
        self.encapsulatedKey = encapsulatedKey
        self.ciphertext = ciphertext
    }
}

public struct CancelSecret: Equatable, Sendable {
    let bytes: Data
}

public enum SendLaterError: Error, Equatable {
    case tooLarge
    case altered
    case early
    case expired
    case repeated
}

public enum SendLater {
    public static let slot: TimeInterval = 900
    public static let grace: TimeInterval = 3_600
    public static let paddedBytes = 16_384
    static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    static let purpose = Data("delight send-later sample 1".utf8)

    public static func slot(for date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / slot).rounded(.up) * slot)
    }

    public static func seal(
        _ draft: ScheduledDraft, for date: Date, courier: Data
    ) throws -> (send: SealedSend, cancel: CancelSecret) {
        let encoded = try JSONEncoder().encode(draft)
        guard encoded.count <= paddedBytes else { throw SendLaterError.tooLarge }
        let padded = encoded + Data(repeating: UInt8(ascii: " "), count: paddedBytes - encoded.count)
        let id = UUID()
        let release = slot(for: date)
        let secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let cancellation = Data(SHA256.hash(data: secret))
        let recipient = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: courier)
        var context = try HPKE.Sender(recipientKey: recipient, ciphersuite: suite, info: purpose)
        let ciphertext = try context.seal(
            padded, authenticating: binding(id: id, release: release, cancellation: cancellation))
        let send = SealedSend(
            id: id, release: release, cancellation: cancellation, encapsulatedKey: context.encapsulatedKey,
            ciphertext: ciphertext)
        return (send, CancelSecret(bytes: secret))
    }

    static func binding(id: UUID, release: Date, cancellation: Data) -> Data {
        Data("\(id.uuidString) \(release.timeIntervalSince1970) ".utf8) + cancellation
    }
}

public actor Timekeeper {
    public private(set) var held: [SealedSend]
    private var seen: Set<UUID> = []

    public init() {
        held = []
    }

    public func hold(_ send: SealedSend) {
        if seen.insert(send.id).inserted { held.append(send) }
    }

    public func cancel(_ id: UUID, secret: CancelSecret) -> Bool {
        let proof = SHA256.hash(data: secret.bytes)
        guard let index = held.firstIndex(where: { $0.id == id && proof == $0.cancellation }) else { return false }
        held.remove(at: index)
        return true
    }

    public func release(at date: Date) -> [SealedSend] {
        let due = held.filter { $0.release <= date }
        held.removeAll { $0.release <= date }
        return due
    }
}

public actor Courier {
    public nonisolated let publicKey: Data
    private let secret = Curve25519.KeyAgreement.PrivateKey()
    private var handled: Set<UUID> = []
    public private(set) var simulatedDeliveries: [ScheduledDraft] = []

    public init() {
        publicKey = secret.publicKey.rawRepresentation
    }

    public func deliver(_ send: SealedSend, at date: Date) throws {
        guard send.release == SendLater.slot(for: send.release) else { throw SendLaterError.altered }
        guard date >= send.release else { throw SendLaterError.early }
        guard date <= send.release.addingTimeInterval(SendLater.grace) else { throw SendLaterError.expired }
        guard !handled.contains(send.id) else { throw SendLaterError.repeated }
        let draft = try open(send)
        handled.insert(send.id)
        simulatedDeliveries.append(draft)
    }

    private func open(_ send: SealedSend) throws -> ScheduledDraft {
        do {
            var context = try HPKE.Recipient(
                privateKey: secret, ciphersuite: SendLater.suite, info: SendLater.purpose,
                encapsulatedKey: send.encapsulatedKey)
            let padded = try context.open(
                send.ciphertext,
                authenticating: SendLater.binding(
                    id: send.id, release: send.release, cancellation: send.cancellation))
            return try JSONDecoder().decode(ScheduledDraft.self, from: padded)
        } catch {
            throw SendLaterError.altered
        }
    }
}
