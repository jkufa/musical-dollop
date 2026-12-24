import Foundation
import ImageIO
import MailCurl
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import MailCore

struct ReaderImagesTests {
    private func fixture(_ type: UTType = .png, width: Int = 8, height: Int = 4, frames: Int = 1) throws -> Data {
        let bitmap = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let bytes = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(bytes, type.identifier as CFString, frames, nil))
        for index in 0..<frames {
            bitmap.setFillColor(gray: CGFloat(index % 2), alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let image = try #require(bitmap.makeImage())
            CGImageDestinationAddImage(destination, image, nil)
        }
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    @Test func loadsLocalImagesOfflineAndOnlyFetchesWithMessageConsent() async throws {
        let logo = try fixture()
        let photo = try fixture(.jpeg)
        let sources = [
            "HTTPS://cdn.example.org:443/photo", "cid:unresolved", "CiD:logo%40example.org",
            "DATA:IMAGE/JPEG;BASE64," + photo.base64EncodedString(), "cid:logo%40example.org",
        ]
        let inline = [sources[2]: logo]
        let requests = Mutex<[String]>([])
        let fetch: ReaderImages.Fetch = { url, _, _ in
            requests.withLock { $0.append(url) }
            return .init(status: 200, data: logo)
        }
        let offline = await ReaderImages.load(sources, inline: inline, allowRemote: false, fetch: fetch)
        #expect(requests.withLock { $0.isEmpty })
        #expect(offline.mapValues(\.mimeType) == [2: "image/png", 3: "image/jpeg"])
        #expect(offline[2]?.data == logo)
        let loaded = await ReaderImages.load(sources, inline: inline, allowRemote: true, fetch: fetch)
        #expect(loaded.mapValues(\.mimeType) == [0: "image/png", 2: "image/png", 3: "image/jpeg"])
        let next = await ReaderImages.load(sources, inline: [:], allowRemote: false, fetch: fetch)
        #expect(next.mapValues(\.mimeType) == [3: "image/jpeg"])
        #expect(requests.withLock { $0 } == [sources[0]])
    }

    @Test func suppliedImagesUseTheSameValidationWithoutTheNetworkLoader() async throws {
        let logo = try fixture()
        let sources = [
            "https://cdn.example.org/a", "https://cdn.example.org/missing", "https://127.0.0.1/", "cid:logo",
        ]
        let requests = Mutex<[String]>([])
        let images = await ReaderImages.load(sources, inline: [sources[3]: logo]) { url, limit in
            requests.withLock { $0.append(url) }
            return url.hasSuffix("/a") && logo.count <= limit ? logo : nil
        }
        #expect(images.mapValues(\.data) == [0: logo, 3: logo])
        #expect(requests.withLock { $0.sorted() } == [sources[0], sources[1]])
        let rejected = await ReaderImages.load([sources[0]], inline: [:]) { _, _ in Data("<svg>".utf8) }
        #expect(rejected.isEmpty)
    }

    @Test func dropsInvalidMediaWithoutDroppingGoodNeighbors() async throws {
        let good = try fixture(.gif)
        let bad = [
            Data(), Data("<svg></svg>".utf8), Data(good.prefix(12)), try fixture(.gif, frames: 129),
            try fixture(width: 16_385), Data(repeating: 0, count: ReaderImages.imageByteLimit + 1),
        ]
        let inline = Dictionary(uniqueKeysWithValues: (bad + [good]).enumerated().map { ("cid:\($0)", $1) })
        let sources =
            inline.keys.sorted() + [
                "data:image/png;base64," + good.base64EncodedString(), "data:image/gif;base64,??",
                "data:text/plain;base64," + good.base64EncodedString(),
            ]
        let result = await ReaderImages.load(sources, inline: inline, allowRemote: false)
        #expect(result.mapValues(\.mimeType) == [bad.count: "image/gif"])
    }

    @Test func animatedMailDisplaysOneStillFrame() async throws {
        let animated = try fixture(.gif, frames: 3)
        let images = await ReaderImages.load(["cid:note"], inline: ["cid:note": animated], allowRemote: false)
        let firstFrame = try #require(images[0])
        #expect(firstFrame.mimeType == "image/png")
        let source = try #require(CGImageSourceCreateWithData(firstFrame.data as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 1)
    }

    @Test func restrictsPixelCostBeforeDecodingAndDownsamplesLargeImages() throws {
        let large = try fixture(width: 4_096, height: 128)
        var budget = 4_096 * 128
        let resized = try #require(ReaderImages.raster(large, declaredType: nil, remainingPixels: &budget))
        #expect(budget == 0)
        let source = try #require(CGImageSourceCreateWithData(resized.data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 2_048)
        #expect(image.height == 64)
        #expect(ReaderImages.raster(large, declaredType: nil, remainingPixels: &budget) == nil)
    }

    @Test func rejectsUnsafeURLsBeforeTransport() async {
        let sources = [
            "http://example.org/image", "//example.org/image", "file:///image", "https://name@example.org/",
            "https://name:pass@example.org", "https://example.org:8080", "https://example.org/\u{0}",
            "https://example.org/%0D%0A", "https://example.org\\@test.com", "https://localhost/",
            "https://local.host.local./", "https://a.localhost/", "https://host.home.arpa/",
            "https://127.1/", "https://2130706433/", "https://[::1]/", "https://[::ffff:169.254.1.1]/",
        ]
        let images = await ReaderImages.load(sources, inline: [:], allowRemote: true) { _, _, _ in
            Issue.record("Unexpected network request")
            return .init(status: 200, data: Data())
        }
        #expect(images.isEmpty)
    }

    @Test func screensResolvedIPv4AndIPv6Peers() {
        for address in [
            "0.1.2.3", "10.0.0.1", "100.64.0.1", "100.127.255.255", "127.0.0.1", "169.254.169.254",
            "172.16.0.1", "172.31.255.255", "192.0.0.1", "192.0.2.1", "192.88.99.2", "192.168.0.1",
            "198.19.255.255", "198.51.100.1", "203.0.113.255", "224.0.0.1", "240.0.0.1", "255.255.255.255",
            "::", "::1", "::ffff:127.0.0.1", "64:ff9b::a00:1", "100::1", "2001::1", "2001:1ff::1",
            "2001:db8::1", "2002:7f00:1::", "3fff:fff::1", "fc00::1", "fd00::1", "fe80::1", "ff02::1",
        ] {
            #expect(!MailImageAllowsHost(address))
        }
        for address in ["8.8.8.8", "100.128.0.1", "172.32.1.2", "2001:4860:4860::8888", "2606:4700:4700::1111"] {
            #expect(MailImageAllowsHost(address))
        }
    }

    @Test func rejectsRedirectsFailuresAndInvalidResponses() async throws {
        let logo = try fixture()
        let statuses = [200, 301, 404, 503, 0, 200, 200]
        let sources = statuses.indices.map { "https://images.example.org/\($0)" }
        let images = await ReaderImages.load(sources, inline: [:], allowRemote: true) { url, limit, _ in
            let index = sources.firstIndex(of: url) ?? 0
            if index == 5 { return .init(status: 200, data: Data("<html>".utf8)) }
            if index == 6 { return .init(status: 200, data: Data(repeating: 1, count: limit + 1)) }
            return .init(status: statuses[index], data: logo)
        }
        #expect(images.mapValues(\.data) == [0: logo])
    }

    @Test func boundsTotalTransferEvenWhenEveryResponseFails() async {
        let sources = (0..<24).map { "https://images.example.org/\($0)" }
        let transferred = Mutex(0)
        let images = await ReaderImages.load(sources, inline: [:], allowRemote: true) { _, limit, _ in
            transferred.withLock { $0 += limit }
            return .init(status: 500, data: Data(count: limit))
        }
        #expect(images.isEmpty)
        #expect(transferred.withLock { $0 } == 16_000_000)
    }

    @Test func cancellationStopsSchedulingAndDropsLateResponses() async throws {
        let logo = try fixture()
        let sources = (0..<20).map { "https://images.example.org/\($0)" }
        let count = Mutex(0)
        let task = Task {
            await ReaderImages.load(sources, inline: [:], allowRemote: true) { _, _, _ in
                count.withLock { $0 += 1 }
                do {
                    try await Task.sleep(for: .seconds(5))
                    Issue.record("Expected cancellation")
                } catch {
                    #expect(Task.isCancelled)
                }
                return .init(status: 200, data: logo)
            }
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while count.withLock({ $0 }) < ReaderImages.parallelRequests && .now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        #expect(await task.value.isEmpty)
        #expect(count.withLock { $0 } == ReaderImages.parallelRequests)
    }
}
