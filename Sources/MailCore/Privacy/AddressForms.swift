import Foundation

struct AddressForms: Equatable, Sendable {
    private var sorted: [[UInt8]]

    init(_ forms: [String]) { self.init(sorting: forms.map(Self.bytes)) }

    private init(sorting forms: [[UInt8]]) {
        sorted = forms.sorted { $0.lexicographicallyPrecedes($1) }.reduce(into: []) { kept, form in
            if let last = kept.last, form.starts(with: last) { return }
            kept.append(form)
        }
    }

    func isSubset(of other: AddressForms) -> Bool {
        sorted.allSatisfy { form in form.withUnsafeBufferPointer { other.matchesStart(of: $0[...]) } }
    }

    mutating func formUnion(_ other: AddressForms) { self = AddressForms(sorting: sorted + other.sorted) }

    func appear(in text: String) -> Bool {
        Self.bytes(text).withUnsafeBufferPointer { bytes in
            bytes.indices.contains { matchesStart(of: bytes[$0...]) }
        }
    }

    private func matchesStart(of text: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        let text = UnsafeBufferPointer(rebasing: text)
        guard let start = text.baseAddress else { return false }
        func compare(_ form: [UInt8]) -> Int32 { memcmp(form, start, min(form.count, text.count)) }
        var (low, high) = (0, sorted.count)
        while low < high {
            let middle = (low + high) / 2
            let order = compare(sorted[middle])
            if order < 0 || order == 0 && sorted[middle].count <= text.count { low = middle + 1 } else { high = middle }
        }
        return low > 0 && sorted[low - 1].count <= text.count && compare(sorted[low - 1]) == 0
    }

    private static func bytes(_ text: String) -> [UInt8] { Array(text.precomposedStringWithCanonicalMapping.utf8) }
}
