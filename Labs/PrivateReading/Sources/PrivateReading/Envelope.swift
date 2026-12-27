import CryptoKit
import Foundation
import NIOCore
import NIOHTTP1
import ObliviousHTTP
import ObliviousX

public enum EnvelopeError: Error, Equatable {
    case unknownKey
    case unsupported
    case undecipherable
    case malformed
    case tooLarge
}

public enum Envelope {
    public static let requestType = "message/ohttp-req"
    public static let responseType = "message/ohttp-res"
    public static let paddedRequestBytes = 4_096
    public static let responseBuckets = [65_536, 262_144, 1_048_576, 4_194_304]
    static let requestLabel = "message/bhttp request"
    static let responseLabel = "message/bhttp response"
    static let suite = HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_128)
    static let suiteIdentifiers: [UInt8] = [0x00, 0x20, 0x00, 0x01, 0x00, 0x01]
    static let responseOverhead = 32
    public static let sealedResponseLengths = responseBuckets.map { $0 + responseOverhead }

    static func padded(_ buffer: ByteBuffer, to size: Int) throws -> Data {
        guard buffer.readableBytes <= size else { throw EnvelopeError.tooLarge }
        return Data(buffer.readableBytesView) + Data(count: size - buffer.readableBytes)
    }

    static func bucket(for size: Int) throws -> Int {
        guard let bucket = responseBuckets.first(where: { size <= $0 }) else { throw EnvelopeError.tooLarge }
        return bucket
    }
}

public struct GatewayKey: Equatable, Sendable {
    public let identifier: UInt8
    public let publicKey: Data

    public init(identifier: UInt8, publicKey: Data) {
        self.identifier = identifier
        self.publicKey = publicKey
    }

    public init(configuration: Data) throws {
        let bytes = [UInt8](configuration)
        guard bytes.count >= 41, Array(bytes[1...2]) == Array(Envelope.suiteIdentifiers[0...1]) else {
            throw EnvelopeError.unsupported
        }
        let length = Int(bytes[35]) << 8 | Int(bytes[36])
        let algorithms = bytes[37...]
        guard length >= 4, length % 4 == 0, algorithms.count == length else { throw EnvelopeError.malformed }
        let supported = stride(from: algorithms.startIndex, to: algorithms.endIndex, by: 4).contains { start in
            Array(algorithms[start..<start + 4]) == Array(Envelope.suiteIdentifiers[2...5])
        }
        guard supported else { throw EnvelopeError.unsupported }
        self.init(identifier: bytes[0], publicKey: Data(bytes[3..<35]))
    }

    public var configuration: Data {
        let suite = Envelope.suiteIdentifiers
        return Data([identifier] + suite[0...1]) + publicKey + Data([0, 4] + suite[2...5])
    }

    var agreementKey: Curve25519.KeyAgreement.PublicKey {
        get throws { try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey) }
    }
}

public struct SealedRequest: Sendable {
    public let body: Data
    private let context: HPKE.Sender

    public init(path: String, authority: String, date: Date, key: GatewayKey) throws {
        let date = RequestDate.header(for: date)
        try self.init(message: Self.message(path: path, authority: authority, date: date), key: key)
    }

    package init(message: Data, key: GatewayKey) throws {
        (body, context) = try OHTTPEncapsulation.encapsulateRequest(
            keyID: key.identifier, publicKey: key.agreementKey, ciphersuite: Envelope.suite,
            mediaType: Envelope.requestLabel, content: message)
    }

    package static func fits(path: String, authority: String) -> Bool {
        let date = RequestDate.header(for: Date(timeIntervalSince1970: 0))
        return (try? message(path: path, authority: authority, date: date)) != nil
    }

    package static func message(path: String, authority: String, date: String) throws -> Data {
        var headers = HTTPHeaders()
        headers.add(name: "host", value: authority)
        headers.add(name: "date", value: date)
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: path, headers: headers)
        let serializer = BHTTPSerializer()
        var message = ByteBuffer()
        serializer.serialize(.request(.head(head)), into: &message)
        serializer.serialize(.request(.end(nil)), into: &message)
        return try Envelope.padded(message, to: Envelope.paddedRequestBytes)
    }

    public func open(_ response: Data) throws -> (status: Int, body: Data) {
        let plaintext: Data
        do {
            plaintext = try OHTTPEncapsulation.decapsulateResponse(
                responsePayload: response, mediaType: Envelope.responseLabel, context: context,
                ciphersuite: Envelope.suite)
        } catch {
            throw EnvelopeError.undecipherable
        }
        var parser = BHTTPParser(role: .client)
        parser.append(ByteBuffer(bytes: plaintext))
        parser.completeBodyReceived()
        var status: Int?
        var body = Data()
        while let part = try parser.nextMessage() {
            switch part {
            case .response(.head(let head)): status = Int(head.status.code)
            case .response(.body(let chunk)): body.append(contentsOf: chunk.readableBytesView)
            case .response(.end):
                guard let status, (200..<600).contains(status),
                    try OpenedRequest.message(status: status, body: body) == plaintext
                else { throw EnvelopeError.malformed }
                return (status, body)
            case .request: throw EnvelopeError.malformed
            }
        }
        throw EnvelopeError.malformed
    }
}

public struct GatewayIdentity: Sendable {
    public let key: GatewayKey
    private let secret: Curve25519.KeyAgreement.PrivateKey

    public init(identifier: UInt8 = 1) {
        self.init(identifier: identifier, secret: Curve25519.KeyAgreement.PrivateKey())
    }

    init(identifier: UInt8, secret: Curve25519.KeyAgreement.PrivateKey) {
        self.secret = secret
        key = GatewayKey(identifier: identifier, publicKey: secret.publicKey.rawRepresentation)
    }

    public func open(_ encapsulated: Data) throws -> OpenedRequest {
        guard let (header, consumed) = OHTTPEncapsulation.parseRequestHeader(encapsulatedRequest: encapsulated) else {
            throw EnvelopeError.malformed
        }
        guard header.keyID == key.identifier else { throw EnvelopeError.unknownKey }
        guard Array(header.headerBytes.dropFirst()) == Envelope.suiteIdentifiers else {
            throw EnvelopeError.unsupported
        }
        let decapsulator = OHTTPEncapsulation.RequestDecapsulator(
            requestHeader: header, message: encapsulated.dropFirst(consumed))
        let plaintext: Data
        let context: HPKE.Recipient
        do {
            (plaintext, context) = try decapsulator.decapsulate(
                mediaType: Envelope.requestLabel, privateKey: secret)
        } catch {
            throw EnvelopeError.undecipherable
        }
        return OpenedRequest(plaintext: plaintext, encapsulatedKey: header.encapsulatedKey, context: context)
    }
}

public struct OpenedRequest: Sendable {
    public let isWellFormed: Bool
    public let method: String
    public let authority: String
    public let path: String
    public let headers: [String: String]
    public let date: Date?
    public let encapsulatedKey: Data
    private let context: HPKE.Recipient

    init(plaintext: Data, encapsulatedKey: Data, context: HPKE.Recipient) {
        let head = try? Self.head(of: plaintext)
        let fields = head?.headers.map { ($0.name.lowercased(), $0.value) } ?? []
        headers = Dictionary(fields, uniquingKeysWith: { "\($0), \($1)" })
        method = head?.method.rawValue ?? ""
        path = head?.uri ?? ""
        authority = headers["host"] ?? ""
        date = headers["date"].flatMap(RequestDate.parse)
        isWellFormed = Self.isCanonical(plaintext, path: path, authority: authority, date: date)
        self.encapsulatedKey = encapsulatedKey
        self.context = context
    }

    private static func isCanonical(_ plaintext: Data, path: String, authority: String, date: Date?) -> Bool {
        guard let header = date.map(RequestDate.header),
            let expected = try? SealedRequest.message(path: path, authority: authority, date: header)
        else { return false }
        return expected == plaintext
    }

    private static func head(of plaintext: Data) throws -> HTTPRequestHead {
        var parser = BHTTPParser(role: .server)
        parser.append(ByteBuffer(bytes: plaintext))
        parser.completeBodyReceived()
        var head: HTTPRequestHead?
        var ended = false
        while let part = try parser.nextMessage() {
            switch part {
            case .request(.head(let value)): head = value
            case .request(.end): ended = true
            case .request(.body), .response: throw EnvelopeError.malformed
            }
        }
        guard ended, let head else { throw EnvelopeError.malformed }
        return head
    }

    public func seal(status: Int, body: Data = Data()) throws -> Data {
        try OHTTPEncapsulation.encapsulateResponse(
            context: context, encapsulatedKey: encapsulatedKey, mediaType: Envelope.responseLabel,
            ciphersuite: Envelope.suite, content: Self.message(status: status, body: body))
    }

    static func message(status: Int, body: Data) throws -> Data {
        let head = HTTPResponseHead(version: .http1_1, status: .init(statusCode: status))
        let serializer = BHTTPSerializer()
        var message = ByteBuffer()
        serializer.serialize(.response(.head(head)), into: &message)
        serializer.serialize(.response(.body(.byteBuffer(ByteBuffer(bytes: body)))), into: &message)
        serializer.serialize(.response(.end(nil)), into: &message)
        return try Envelope.padded(message, to: Envelope.bucket(for: message.readableBytes))
    }
}

enum RequestDate {
    private static let style = Date.VerbatimFormatStyle(
        format: """
            \(weekday: .abbreviated), \(day: .twoDigits) \(month: .abbreviated) \(year: .defaultDigits) \
            \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\
            \(second: .twoDigits) GMT
            """,
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .gregorian))

    static func header(for date: Date) -> String {
        let minute = (date.timeIntervalSince1970 / 60).rounded(.down) * 60
        return Date(timeIntervalSince1970: minute).formatted(style)
    }

    static func parse(_ value: String) -> Date? {
        return try? Date(value, strategy: style.parseStrategy)
    }
}
