import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PrivateReading

public struct SenderOrigin: Sendable {
    let servers: [LoopbackServer]
    public var ports: [Int] { servers.map(\.port) }

    public static func start(
        connected: (@Sendable () async -> Void)? = nil, observe: @escaping @Sendable (Sighting) async -> Void
    ) async throws -> Self {
        let images = Images()
        let respond: @Sendable (Request) async throws -> Reply = { request in
            guard request.head.method == .GET else { return Reply(status: 405) }
            let path = String(request.head.uri.prefix { $0 != "?" })
            switch path {
            case "/redirect": return Reply(status: 302, location: "/photo/redirected")
            case "/page": return Reply(status: 200, type: "text/html", body: Data("<p>Not an image</p>".utf8))
            case "/large": return Reply(status: 200, type: "image/png", body: Data(count: 4_000_001))
            case "/slow":
                return Reply(
                    status: 200, type: "image/png", body: try await images.png("/pixel"), deadline: .now + .seconds(25))
            default:
                guard path.hasPrefix("/photo/") || path.hasPrefix("/logo/") || path.hasPrefix("/pixel") else {
                    return Reply(status: 404)
                }
                return Reply(status: 200, type: "image/png", body: try await images.png(path))
            }
        }
        let local = try await LoopbackServer.start(
            .sender, address: "127.0.0.1", connected: connected, observe: observe, respond: respond)
        do {
            let direct = try await LoopbackServer.start(
                .sender, address: "::1", connected: connected, observe: observe, respond: respond)
            return Self(servers: [local, direct])
        } catch {
            await local.stop()
            throw error
        }
    }

    public func stop() async {
        for server in servers { await server.stop() }
    }
}

private actor Images {
    private var cache: [String: Data] = [:]

    func png(_ path: String) throws -> Data {
        if let bytes = cache[path] { return bytes }
        let photo = path.hasPrefix("/photo/")
        let pixel = path.hasPrefix("/pixel")
        let width = photo ? 960 : (pixel ? 1 : 192)
        let height = photo ? 480 : (pixel ? 1 : 64)
        guard
            let canvas = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }

        let seed = Array(SHA256.hash(data: Data(path.utf8)))
        let palette = Palette(seed: seed[0])
        if photo {
            palette.landscape(on: canvas, sun: 560 + CGFloat(seed[1]))
        } else {
            palette.mark(on: canvas)
        }
        let bytes = NSMutableData()
        guard let image = canvas.makeImage(),
            let writer = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), bytes.length < 65_000 else { throw CocoaError(.fileWriteUnknown) }
        if cache.count >= 128, let first = cache.keys.first { cache.removeValue(forKey: first) }
        cache[path] = bytes as Data
        return bytes as Data
    }
}

private struct Palette {
    let sky: CGColor
    let ridge: CGColor
    let lake: CGColor
    let ink: CGColor
    let light = CGColor(red: 1, green: 0.94, blue: 0.77, alpha: 1)

    init(seed: UInt8) {
        let colors: [Int] =
            switch seed % 4 {
            case 0: [0xFEBD86, 0xCF755A, 0x63959C, 0x183642]
            case 1: [0xAECFCE, 0x678D93, 0x4A8581, 0x113E43]
            case 2: [0xFFC3B6, 0x976D92, 0x7071A0, 0x282B4C]
            default: [0xF8D395, 0xB68B63, 0x659C92, 0x203D37]
            }
        let shades = colors.map { value in
            CGColor(
                red: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        sky = shades[0]
        ridge = shades[1]
        lake = shades[2]
        ink = shades[3]
    }

    func mark(on canvas: CGContext) {
        canvas.setFillColor(ink)
        canvas.fill(CGRect(x: 0, y: 0, width: 192, height: 64))
        canvas.setFillColor(sky)
        canvas.fillEllipse(in: CGRect(x: 94, y: 27, width: 24, height: 24))
        canvas.setFillColor(light)
        canvas.polygon([(50, 14), (79, 49), (98, 25), (109, 36), (135, 14)])
    }

    func landscape(on canvas: CGContext, sun: CGFloat) {
        canvas.setFillColor(sky)
        canvas.fill(CGRect(x: 0, y: 0, width: 960, height: 480))
        canvas.setFillColor(light)
        canvas.fillEllipse(in: CGRect(x: sun - 54, y: 285, width: 108, height: 108))
        canvas.setFillColor(ridge)
        canvas.polygon([
            (0, 275), (100, 323), (167, 311), (318, 413), (379, 347), (414, 355), (548, 244), (680, 285),
            (731, 253), (830, 304), (960, 270), (960, 125), (0, 125),
        ])
        canvas.setFillColor(light)
        canvas.polygon([(215, 344), (318, 413), (379, 347), (308, 377), (317, 356), (280, 370)])
        canvas.setFillColor(lake)
        canvas.polygon([
            (0, 332), (257, 226), (355, 259), (496, 193), (737, 217), (960, 332), (960, 0), (0, 0),
        ])
        canvas.setFillColor(sky)
        canvas.fill(CGRect(x: 0, y: 152, width: 960, height: 37))
        for index in 0..<16 {
            let width = CGFloat(22 + (index * 83) % 104)
            canvas.setFillColor(index.isMultiple(of: 3) ? light : sky)
            canvas.fill(
                CGRect(
                    x: sun - width / 2 + CGFloat(index % 4 * 9), y: CGFloat(182 - index * 10), width: width, height: 3))
        }
        canvas.setFillColor(ink)
        canvas.polygon([(0, 202), (162, 144), (434, 87), (552, 0), (0, 0)])
        canvas.polygon([(699, 0), (882, 56), (960, 124), (960, 0)])
        for index in 0..<23 {
            let xPosition = CGFloat(index * 18)
            let base = 177 - xPosition / 4
            let height = CGFloat((index * 53) % 87 + 66) * (1 - xPosition / 570)
            for level in 0..<3 {
                let span = height * CGFloat(5 - level) / 22
                let bottom = base + CGFloat(level) * height / 4
                canvas.polygon([
                    (xPosition - span, bottom), (xPosition, bottom + height / 2), (xPosition + span, bottom),
                ])
            }
        }
    }
}

extension CGContext {
    fileprivate func polygon(_ vertices: [(CGFloat, CGFloat)]) {
        addLines(between: vertices.map { CGPoint(x: $0.0, y: $0.1) })
        fillPath()
    }
}
