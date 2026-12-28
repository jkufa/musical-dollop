import CryptoKit
import Foundation
import Testing

@testable import PrivateReading

private struct WireRequest: Decodable {
    let authority: String
    let path: String
    let date: TimeInterval
    let sha256: Data
}

private struct WireReply: Decodable {
    let status: Int
    let bytes: Int
    let length: Int
    let sha256: Data
}

private struct WireFixture: Decodable {
    let requests: [WireRequest]
    let replies: [WireReply]
}

@Suite("The format shared with the Go gateway’s tests")
struct GatewayWireTests {
    private func fixture() throws -> WireFixture {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Services/ImageGateway/testdata/wire.json").standardizedFileURL
        return try JSONDecoder().decode(WireFixture.self, from: Data(contentsOf: file))
    }

    private func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    @Test func requestsMatchTheGatewaysFixture() throws {
        for item in try fixture().requests {
            let date = RequestDate.header(for: Date(timeIntervalSince1970: item.date))
            let message = try SealedRequest.message(path: item.path, authority: item.authority, date: date)
            #expect(digest(message) == item.sha256, "\(item.path)")
        }
    }

    @Test func repliesMatchTheGatewaysFixture() throws {
        for item in try fixture().replies {
            let body = Data((0..<item.bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            let message = try OpenedRequest.message(status: item.status, body: body)
            #expect(message.count == item.length)
            #expect(digest(message) == item.sha256, "\(item.status) with \(item.bytes) bytes")
        }
    }
}
