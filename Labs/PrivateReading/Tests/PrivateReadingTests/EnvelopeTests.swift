import CryptoKit
import Foundation
import NIOCore
import NIOHTTP1
import ObliviousHTTP
import Testing

@testable import PrivateReading

struct EnvelopeTests {
    private func hex(_ value: String) throws -> Data {
        let digits = Array(value)
        return try Data(
            stride(from: 0, to: digits.count, by: 2).map { try #require(UInt8(String(digits[$0...$0 + 1]), radix: 16)) }
        )
    }

    private func sealed(for identity: GatewayIdentity, path: String = "/hero.png") throws -> SealedRequest {
        try SealedRequest(path: path, authority: "images.example", date: .now, key: identity.key)
    }

    @Test func opensThePublishedRequestFromRFC9458() throws {
        let secret = try Curve25519.KeyAgreement.PrivateKey(
            rawRepresentation: hex("3c168975674b2fa8e465970b79c8dcf09f1c741626480bd4c6162fc5b6a98e1a"))
        let identity = GatewayIdentity(identifier: 1, secret: secret)
        let published = try hex(
            "01002031e1f05a740102115220e9af918f738674aec95f54db6e04eb705aae8e79815500080001000100010003")
        #expect(try GatewayKey(configuration: published) == identity.key)
        let request = try identity.open(
            hex(
                "010020000100014b28f881333e7c164ffc499ad9796f877f4e1051ee6d31bad19dec96c208b4726374e469135906992e"
                    + "1268c594d2a10c695d858c40a026e7965e7d86b83dd440b2c0185204b4d63525"))
        #expect(request.method == "GET")
        #expect(request.authority == "example.com")
        #expect(request.path == "/")
    }

    @Test func roundTripsAKeyConfigurationAndRejectsUnsupportedOnes() throws {
        let key = GatewayIdentity(identifier: 9).key
        #expect(try GatewayKey(configuration: key.configuration) == key)
        var otherKEM = key.configuration
        otherKEM[2] = 0x10
        #expect(throws: EnvelopeError.unsupported) { try GatewayKey(configuration: otherKEM) }
        var otherCipher = key.configuration
        otherCipher[otherCipher.count - 1] = 3
        #expect(throws: EnvelopeError.unsupported) { try GatewayKey(configuration: otherCipher) }
        #expect(throws: EnvelopeError.self) { try GatewayKey(configuration: key.configuration.dropLast()) }
    }

    @Test func protectsBothDirectionsAndHidesLengths() throws {
        let identity = GatewayIdentity()
        let short = try sealed(for: identity, path: "/a")
        let long = try sealed(for: identity, path: "/" + String(repeating: "b", count: 2_000))
        #expect(short.body.count == long.body.count)
        #expect(short.body.range(of: Data("images.example".utf8)) == nil)
        let small = try identity.open(short.body).seal(status: 200, body: Data("one".utf8))
        let larger = try identity.open(long.body).seal(status: 404, body: Data(repeating: 7, count: 50_000))
        #expect(small.count == larger.count)
        #expect(try short.open(small).body == Data("one".utf8))
        let missing = try long.open(larger)
        #expect(missing.status == 404)
        #expect(missing.body == Data(repeating: 7, count: 50_000))
        #expect(throws: EnvelopeError.undecipherable) { try long.open(small) }
    }

    @Test func rejectsTamperingWrongKeysAndOversizedMessages() throws {
        let identity = GatewayIdentity()
        let request = try sealed(for: identity)
        var altered = request.body
        altered[altered.count - 20] ^= 1
        #expect(throws: EnvelopeError.undecipherable) { try identity.open(altered) }
        #expect(throws: EnvelopeError.undecipherable) { try GatewayIdentity().open(request.body) }
        #expect(throws: EnvelopeError.unknownKey) { try GatewayIdentity(identifier: 2).open(request.body) }
        #expect(throws: EnvelopeError.malformed) { try identity.open(Data([1, 2, 3])) }
        #expect(throws: EnvelopeError.tooLarge) {
            try sealed(for: identity, path: "/" + String(repeating: "x", count: Envelope.paddedRequestBytes))
        }
        let opened = try identity.open(request.body)
        #expect(throws: EnvelopeError.tooLarge) {
            try opened.seal(status: 200, body: Data(count: Envelope.responseBuckets[3] + 1))
        }
    }

    @Test func sendsTheMinuteInsteadOfThePreciseClock() throws {
        let identity = GatewayIdentity()
        let date = Date(timeIntervalSince1970: 1_798_126_437)
        let request = try SealedRequest(path: "/", authority: "images.example", date: date, key: identity.key)
        let opened = try identity.open(request.body)
        #expect(opened.date == Date(timeIntervalSince1970: 1_798_126_380))
        #expect(opened.headers.keys.sorted() == ["date", "host"])
    }

    private static let date = "Thu, 24 Dec 2026 15:00:00 GMT"

    private func request(_ headers: HTTPHeaders, for identity: GatewayIdentity, trailers: HTTPHeaders? = nil) throws
        -> SealedRequest
    {
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/hero.png", headers: headers)
        var message = ByteBuffer()
        BHTTPSerializer().serialize(.request(.head(head)), into: &message)
        BHTTPSerializer().serialize(.request(.end(trailers)), into: &message)
        return try SealedRequest(
            message: Envelope.padded(message, to: Envelope.paddedRequestBytes), key: identity.key)
    }

    @Test(
        arguments: [
            [("host", "images.example"), ("date", date), (":path", "/other")],
            [("host", "images.example"), ("date", date), ("expect", "100-continue")],
            [("host", "images.example"), ("date", date), ("Host", "other.example")],
            [("host", "images.example"), ("date", date), ("cookie", "a=b")],
            [("host", "images.example")], [("date", date)],
        ] as [[(String, String)]])
    func marksRequestsOutsideTheNarrowProfileAndStillAnswersThem(_ headers: [(String, String)]) throws {
        let identity = GatewayIdentity()
        let sealed = try request(HTTPHeaders(headers), for: identity)
        let opened = try identity.open(sealed.body)
        #expect(!opened.isWellFormed)
        #expect(try sealed.open(opened.seal(status: 400)).status == 400)
        let usual = HTTPHeaders([("host", "images.example"), ("date", Self.date)])
        #expect(try identity.open(request(usual, for: identity).body).isWellFormed)
        #expect(try !identity.open(request(usual, for: identity, trailers: ["a": "b"]).body).isWellFormed)
    }

    @Test func acceptsOnlyTheExactBytesAClientWrites() throws {
        let identity = GatewayIdentity()
        let message = try SealedRequest.message(path: "/hero.png", authority: "images.example", date: Self.date)
        func isWellFormed(_ message: Data) throws -> Bool {
            try identity.open(SealedRequest(message: message, key: identity.key).body).isWellFormed
        }
        #expect(try isWellFormed(message))
        for (original, replacement) in [("https", "httpx"), ("images.example", "images.exampl3"), ("GET", "PUT")] {
            var altered = message
            altered.replaceSubrange(try #require(message.range(of: Data(original.utf8))), with: Data(replacement.utf8))
            #expect(try !isWellFormed(altered))
        }
        for date in ["Thu, 24 Dec 2026 15:00:49 GMT", "\(Self.date) later", "Fri, 24 Dec 2026 15:00:00 GMT", ""] {
            let message = try SealedRequest.message(path: "/hero.png", authority: "images.example", date: date)
            #expect(try !isWellFormed(message))
        }
        #expect(try !isWellFormed(message.dropLast() + [1]))
        #expect(try !isWellFormed(message.dropLast()))
        #expect(try !isWellFormed(message + [0]))
    }

    @Test func thePreflightAgreesWithSealingAtEveryLength() throws {
        let key = GatewayIdentity().key
        let lengths = 3_980..<4_060
        let fitting = lengths.filter { length in
            SealedRequest.fits(path: "/" + String(repeating: "a", count: length), authority: "a.b")
        }
        let sealed = lengths.filter { length in
            let path = "/" + String(repeating: "a", count: length)
            return (try? SealedRequest(path: path, authority: "a.b", date: .now, key: key)) != nil
        }
        #expect(fitting == sealed)
        #expect(!fitting.isEmpty && fitting.count < lengths.count)
    }

    @Test func answersSealedBytesThatAreNotARequest() throws {
        let identity = GatewayIdentity()
        for message in [Data(), Data([9, 9, 9]), Data(repeating: 0, count: 64)] {
            let sealed = try SealedRequest(message: message, key: identity.key)
            let opened = try identity.open(sealed.body)
            #expect(!opened.isWellFormed)
            #expect(opened.authority.isEmpty)
            #expect(try sealed.open(opened.seal(status: 400)).status == 400)
        }
    }

    @Test(arguments: [101, 103, 199]) func rejectsRepliesWithoutAFinalStatus(_ status: Int) throws {
        let identity = GatewayIdentity()
        let request = try sealed(for: identity)
        let reply = try identity.open(request.body).seal(status: status)
        #expect(throws: (any Error).self) { try request.open(reply) }
    }
}
