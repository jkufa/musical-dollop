import Foundation

public struct ReaderImage: Sendable {
    public let data: Data
    public let mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

public enum ReaderImages {
    @concurrent
    public static func load(_ sources: [String], inline: [String: Data], allowRemote: Bool) async -> [Int: ReaderImage]
    {
        await load(sources, inline: inline, allowRemote: allowRemote, fetch: fetchRemote)
    }

    @concurrent
    public static func load(
        _ sources: [String], inline: [String: Data],
        remote: @escaping @Sendable (_ url: String, _ byteLimit: Int) async -> Data?
    ) async -> [Int: ReaderImage] {
        await load(sources, inline: inline, allowRemote: true) { url, limit, _ in
            guard let data = await remote(url, limit) else { return Response(status: 0, data: Data()) }
            return Response(status: 200, data: data)
        }
    }
}

extension ReaderImages {
    struct Response: Sendable {
        let status: Int
        let data: Data
    }

    typealias Fetch = @Sendable (String, Int, ContinuousClock.Instant) async -> Response

    static let imageByteLimit = 4_000_000
    static let parallelRequests = 3
    private static let messageByteLimit = 16_000_000

    @concurrent
    static func load(
        _ sources: [String], inline: [String: Data], allowRemote: Bool, fetch: @escaping Fetch
    ) async -> [Int: ReaderImage] {
        var assets = Assets()
        var remote: [(Int, String)] = []
        for (index, source) in sources.prefix(64).enumerated() {
            guard !Task.isCancelled else { return [:] }
            switch source.prefix(5).lowercased() {
            case let prefix where prefix.hasPrefix("cid:"):
                if source.utf8.count > 4, let data = inline[source] {
                    assets.add(data, at: index)
                }
            case "data:":
                if let (data, type) = embedded(source) {
                    assets.add(data, at: index, declaredType: type)
                }
            case "https" where allowRemote:
                if let url = remoteURL(source) {
                    remote.append((index, url))
                }
            default: continue
            }
        }
        if !remote.isEmpty {
            await assets.download(remote, fetch: fetch)
        }
        return Task.isCancelled ? [:] : assets.images
    }

    private static func embedded(_ source: String) -> (Data, String)? {
        guard source.utf8.count <= imageByteLimit * 4 / 3 + 64,
            let comma = source.prefix(48).firstIndex(of: ",")
        else { return nil }
        let header = source[..<comma].lowercased()
        guard header.hasSuffix(";base64") else { return nil }
        let type = String(header.dropFirst(5).dropLast(7))
        guard ["image/jpeg", "image/png", "image/gif", "image/webp"].contains(type),
            let data = Data(base64Encoded: String(source[source.index(after: comma)...]))
        else { return nil }
        return (data, type)
    }

    private struct Assets {
        var images: [Int: ReaderImage] = [:]
        var remainingBytes = messageByteLimit
        var remainingPixels = 32_000_000
        var outputBytes = messageByteLimit

        mutating func add(_ data: Data, at index: Int, declaredType: String? = nil) {
            guard !data.isEmpty, data.count <= min(imageByteLimit, remainingBytes), !Task.isCancelled else { return }
            remainingBytes -= data.count
            let image = autoreleasepool {
                raster(data, declaredType: declaredType, remainingPixels: &remainingPixels)
            }
            guard let image, image.data.count <= outputBytes else { return }
            outputBytes -= image.data.count
            images[index] = image
        }

        mutating func download(_ requests: [(Int, String)], fetch: @escaping Fetch) async {
            let deadline = ContinuousClock.now + .seconds(15)
            await withTaskGroup(of: (Int, Int, Response).self) { group in
                var available = remainingBytes
                var pending = requests.makeIterator()
                var active = 0
                while !Task.isCancelled && .now < deadline && remainingPixels > 0 && outputBytes > 0 {
                    while active < parallelRequests, available > 0, let (index, url) = pending.next() {
                        let limit = min(imageByteLimit, available)
                        available -= limit
                        active += 1
                        group.addTask {
                            (index, limit, await fetch(url, limit, deadline))
                        }
                    }
                    guard let (index, limit, response) = await group.next() else { break }
                    active -= 1
                    available += max(0, limit - response.data.count)
                    if (200..<300).contains(response.status), response.data.count <= limit {
                        add(response.data, at: index)
                    }
                }
                group.cancelAll()
            }
        }
    }
}
