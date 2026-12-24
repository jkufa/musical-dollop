import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ReaderImages {
    static func raster(_ data: Data, declaredType: String?, remainingPixels: inout Int) -> ReaderImage? {
        guard let type = rasterType(data), let mimeType = type.preferredMIMEType,
            declaredType == nil || declaredType == mimeType,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == type.identifier,
            CGImageSourceGetStatus(source) == .statusComplete, (1...128).contains(CGImageSourceGetCount(source)),
            let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = size[kCGImagePropertyPixelWidth] as? Int,
            let height = size[kCGImagePropertyPixelHeight] as? Int,
            (1...16_384).contains(width), (1...16_384).contains(height),
            width * height <= min(16_000_000, remainingPixels)
        else { return nil }

        remainingPixels -= width * height
        let maximum = 2_048
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete, !Task.isCancelled
        else { return nil }
        if max(width, height) <= maximum && CGImageSourceGetCount(source) == 1 {
            return ReaderImage(data: data, mimeType: mimeType)
        }

        let output = type == .jpeg ? UTType.jpeg : .png
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, output.identifier as CFString, 1, nil),
            let outputType = output.preferredMIMEType
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), encoded.length <= imageByteLimit else { return nil }
        return ReaderImage(data: encoded as Data, mimeType: outputType)
    }

    private static func rasterType(_ data: Data) -> UTType? {
        if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return .png }
        if data.starts(with: [255, 216, 255]) { return .jpeg }
        if data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) { return .gif }
        if data.starts(with: "RIFF".utf8) && data.dropFirst(8).starts(with: "WEBP".utf8) { return .webP }
        return nil
    }
}
