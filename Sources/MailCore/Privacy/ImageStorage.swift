import CryptoKit
import Foundation
import Synchronization
import os

public enum ImageStorageError: Error {
    case locked
    case replaced
}

protocol ImageStorage: Sendable {
    func name(for key: String) -> String
    func read(_ name: String) -> Data?
    func write(_ data: Data, as name: String) throws
    func keep(_ index: ImageIndex) throws
    func clear() throws
    func confirm() throws
    func remove() throws
}

extension ImageStorage {
    func confirm() throws { return }

    func remove() throws { try clear() }
}

struct ImageIndex: Codable, Sendable {
    var images: [ImageCache.Entry] = []
    var mail = MailLedger()
    var addresses: Set<String> = []
}

final class MemoryImages: ImageStorage {
    private let images = Mutex<[String: Data]>([:])

    func name(for key: String) -> String { ImagePolicy.hex(SHA256.hash(data: Data(key.utf8))) }

    func read(_ name: String) -> Data? { images.withLock { $0[name] } }

    func write(_ data: Data, as name: String) { images.withLock { $0[name] = data } }

    func keep(_ index: ImageIndex) {
        let names = Set(index.images.map(\.name))
        images.withLock { images in images = images.filter { names.contains($0.key) } }
    }

    func clear() { images.withLock { $0 = [:] } }
}

struct SealedImages: ImageStorage {
    static let secretBytes = 32
    private static let overhead = 28
    private static let largestImage = 4_000_000
    private static let largestIndex = 12_000_000
    private static let indexName = "index"
    static let storeName = "delight-image-cache"
    private static let log = Logger(subsystem: "com.jkufa.Delight", category: "PrivateImages")

    private let folder: URL
    private let store: URL
    private let contents: SymmetricKey
    private let names: SymmetricKey
    private let lease: FolderLease

    init(folder: URL, secret: Data, account: String) throws {
        guard secret.count == Self.secretBytes else { throw ImageStorageError.locked }
        func key(_ purpose: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: secret), info: Data("delight images 1 \(purpose) \(account)".utf8),
                outputByteCount: 32)
        }
        self.folder = folder
        store = Self.store(in: folder)
        contents = key("contents")
        names = key("names")
        try Self.prepare(store, in: folder)
        lease = try FolderLease(signing: store)
    }

    func name(for key: String) -> String {
        ImagePolicy.hex(HMAC<SHA256>.authenticationCode(for: Data(key.utf8), using: names))
    }

    func read(_ name: String) -> Data? {
        do { return try open(name, limit: Self.largestImage) } catch {
            Self.log.error("Couldn’t open a cached image.")
            return nil
        }
    }

    func write(_ data: Data, as name: String) throws { try lease.use { try seal(data, as: name) } }

    private func seal(_ data: Data, as name: String) throws {
        let box = try AES.GCM.seal(data, using: contents, authenticating: Data(name.utf8))
        guard let sealed = box.combined else { throw CocoaError(.fileWriteUnknown) }
        try sealed.write(to: url(name), options: .atomic)
    }

    func keep(_ index: ImageIndex) throws {
        let encoded = try JSONEncoder().encode(index)
        guard encoded.count <= Self.largestIndex else { throw CocoaError(.fileWriteOutOfSpace) }
        try lease.use {
            try seal(encoded, as: Self.indexName)
            try sweep(keeping: Set(index.images.map(\.name) + [Self.indexName]))
        }
    }

    func clear() throws { try lease.use { try sweep(keeping: []) } }

    func confirm() throws { try lease.confirm() }

    func remove() throws { try Self.remove(folder) }

    static func remove(_ folder: URL) throws {
        try FolderLease.alone {
            if try FolderLease.kind(of: folder) == S_IFLNK { return try FileManager.default.removeItem(at: folder) }
            let store = store(in: folder)
            if try FolderLease.kind(of: store) != nil { try FileManager.default.removeItem(at: store) }
            guard rmdir(folder.path) != 0 else { return }
            let code = errno
            if ![ENOENT, ENOTDIR, ENOTEMPTY].contains(code) { throw FolderLease.failure(code) }
        }
    }

    private static func store(in folder: URL) -> URL {
        folder.appending(path: storeName, directoryHint: .isDirectory)
    }

    func restore() throws -> (index: ImageIndex?, isEmpty: Bool) {
        let isEmpty = try ownedFiles().isEmpty
        guard let data = try? open(Self.indexName, limit: Self.largestIndex),
            var index = try? JSONDecoder().decode(ImageIndex.self, from: data)
        else {
            try clear()
            return (nil, isEmpty)
        }
        index.images = index.images.filter { size($0.name) == $0.bytes + Self.overhead }
        return (index, isEmpty)
    }

    private func open(_ name: String, limit: Int) throws -> Data {
        guard let size = size(name), size <= limit + Self.overhead else { throw CocoaError(.fileReadTooLarge) }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url(name)))
        return try AES.GCM.open(box, using: contents, authenticating: Data(name.utf8))
    }

    private func url(_ name: String) -> URL { store.appending(path: name, directoryHint: .notDirectory) }

    private func size(_ name: String) -> Int? {
        let values = try? url(name).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        return values?.isRegularFile == true ? values?.fileSize : nil
    }

    private static func prepare(_ store: URL, in folder: URL) throws {
        if try FolderLease.kind(of: folder) == S_IFLNK { try FileManager.default.removeItem(at: folder) }
        if let kind = try FolderLease.kind(of: store), kind != S_IFDIR { try FileManager.default.removeItem(at: store) }
        try FileManager.default.createDirectory(
            at: store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var store = store
        try store.setResourceValues(values)
    }

    private func sweep(keeping names: Set<String>) throws {
        for file in try ownedFiles() where !names.contains(file.lastPathComponent) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func ownedFiles() throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(
            at: store, includingPropertiesForKeys: [.isRegularFileKey])
        return try files.filter { file in
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
            let name = file.lastPathComponent
            return name == Self.indexName || name.wholeMatch(of: /[0-9a-f]{64}/) != nil
                || name.hasPrefix(".dat.nosync")
        }
    }
}
