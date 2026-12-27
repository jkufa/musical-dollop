import Foundation

extension String {
    var percentDecoded: String {
        (0..<3).reduce(self) { value, _ in
            value.replacing(/(?:%[0-9a-fA-F]{2})+/) { match in
                let bytes = match.output.split(separator: "%").compactMap { UInt8($0, radix: 16) }
                return String(bytes: bytes, encoding: .utf8) ?? String(match.output)
            }
        }
    }
}
