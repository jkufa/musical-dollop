import Foundation
@_spi(Pacing) @testable import MailCore
import Synchronization
import Testing

private final class Steps: Sendable {
    let list = Mutex<[String]>([])
}

struct SealedImagesTests {
    private static let account = "reader@example.org"
    private static let hero = "https://images.example/hero.png"
    private let folder = FileManager.default.temporaryDirectory.appending(path: "delight-images-\(UUID().uuidString)")
    private let secrets = FakeSecrets()
    private var store: URL { folder.appending(path: SealedImages.storeName) }

    private func open(
        _ relay: (any ImageRelay)?, account: String = account, limits: CacheLimits = CacheLimits(),
        isNew: Bool = true, now: @escaping @Sendable () -> Date = { .now }
    ) async throws -> PrivateImages {
        try await PrivateImages.open(
            home(account), isNew: isNew, recipients: [account], relay: relay, limits: limits, now: now,
            pacing: .timed { _, _ in await Task.yield() })
    }

    private func home(_ account: String = account) -> PrivateImages.Home {
        PrivateImages.Home(account: account, folder: folder, secrets: secrets)
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "owner" }
            .sorted { $0.path < $1.path }
    }

    private func withFolder(_ body: () async throws -> Void) async throws {
        try await body()
        try FileManager.default.removeItem(at: folder)
    }

    @Test func reopensImagesWithoutAskingForThemAgain() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let mail = ImageFixture.message(1, [Self.hero])
            let thread = try ImageFixture.thread(mail)
            let sources = try ImageFixture.html(Self.hero).images
            let first = try await open(relay)
            await first.sync([thread])
            await first.settle()
            let sent = relay.count
            #expect(relay.fetched == [Self.hero])
            await first.close()
            let second = try await open(relay)
            #expect(await second.open(sources, inline: [:]).count == 1)
            for _ in 0..<3 { await second.sync([thread]) }
            await second.settle()
            #expect(relay.count == sent)
            #expect(await second.report(for: mail)?.progress == .finished)
            await second.close()
            let offline = try await open(nil)
            #expect(await offline.open(sources, inline: [:]).count == 1)
        }
    }

    @Test func nothingReadableReachesTheDisk() async throws {
        try await withFolder {
            let picture = try ImageFixture.picture()
            let relay = FakeRelay(image: picture)
            let images = try await open(relay)
            await images.sync([try ImageFixture.thread(ImageFixture.message(1, [Self.hero]))])
            await images.settle()
            let files = try files()
            #expect(files.count == 2)
            let clues = ["images.example", "hero", "remote-1", "PNG"].map { Data($0.utf8) } + [picture]
            for file in files {
                let bytes = try Data(contentsOf: file)
                #expect(clues.allSatisfy { bytes.range(of: $0) == nil })
                #expect(!file.lastPathComponent.contains("hero"))
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: store.path)
            #expect(attributes[.posixPermissions] as? Int == 0o700)
            #expect(try store.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
    }

    @Test(arguments: [nil, Data(repeating: 7, count: 32), Data([1, 2, 3])]) func aLostOrDamagedKeyStartsEmpty(
        key: Data?
    ) async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let first = try await open(relay)
            await first.sync([try ImageFixture.thread(ImageFixture.message(1, [Self.hero]))])
            await first.settle()
            await first.close()
            secrets.saved.withLock { $0[Self.account] = key }
            let second = try await open(relay)
            #expect(await second.open([Self.hero], inline: [:]).isEmpty)
            #expect(try files().map(\.lastPathComponent) == ["index"])
            #expect(secrets.saved.withLock { $0[Self.account]?.count } == 32)
            await second.sync([try ImageFixture.thread(ImageFixture.message(1, [Self.hero]))])
            await second.settle()
            #expect(relay.fetched == [Self.hero])
        }
    }

    @Test(arguments: ["", "images"]) func aFolderThatCannotBeReachedIsNotCalledErased(_ locked: String) async throws {
        let home = PrivateImages.Home(
            account: Self.account, folder: folder.appending(path: "images"), secrets: secrets)
        let lockedPath = folder.appending(path: locked).path
        await (try await PrivateImages.open(home, recipients: [], relay: nil)).close()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: lockedPath)
        await #expect(throws: (any Error).self) { try await PrivateImages.erase(home) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedPath)
        try await PrivateImages.erase(home)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try FileManager.default.removeItem(at: folder)
    }

    @Test func damagedImagesAreNeverShown() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let html = try ImageFixture.html(Self.hero)
            let images = try await open(relay)
            await images.receive(html)
            await images.settle()
            let file = try #require(try files().first { $0.lastPathComponent != "index" })
            var bytes = try Data(contentsOf: file)
            bytes[bytes.count / 2] ^= 1
            try bytes.write(to: file)
            #expect(await images.open(html.images, inline: [:]).isEmpty)
            #expect(await images.summary(for: html).unavailable == 1)
            #expect(relay.fetched.count == 1)
        }
    }

    @Test func imagesCannotTradePlaces() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let html = try ImageFixture.html(Self.hero, "https://images.example/second.png")
            let images = try await open(relay)
            await images.receive(html)
            await images.settle()
            let blobs = try files().filter { $0.lastPathComponent != "index" }
            #expect(blobs.count == 2)
            let (first, second) = (try Data(contentsOf: blobs[0]), try Data(contentsOf: blobs[1]))
            try second.write(to: blobs[0])
            try first.write(to: blobs[1])
            #expect(await images.open(html.images, inline: [:]).isEmpty)
        }
    }

    @Test func strayFilesAreRemovedOnOpening() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let first = try await open(relay)
            await first.receive(try ImageFixture.html(Self.hero))
            await first.settle()
            await first.close()
            let (stray, foreign) = (String(repeating: "a", count: 64), "notes.txt")
            for name in [stray, foreign] { try Data("half written".utf8).write(to: store.appending(path: name)) }
            let second = try await open(relay)
            #expect(try files().count == 3)
            #expect(!(try files().contains { $0.lastPathComponent == stray }))
            #expect(await second.open([Self.hero], inline: [:]).count == 1)
        }
    }

    @Test(arguments: [false, true]) func evictionFollowsArrivalWhateverWasRead(reading: Bool) async throws {
        try await withFolder {
            let picture = try ImageFixture.picture()
            let relay = FakeRelay(image: picture)
            let sources = (0..<3).map { "https://images.example/\($0).png" }
            let limits = CacheLimits(bytes: picture.count * 2 + 1)
            let first = try await open(relay, limits: limits)
            for source in sources {
                await first.receive(try ImageFixture.html(source))
                await first.settle()
                if reading { _ = await first.open([sources[0]], inline: [:]) }
            }
            await first.close()
            #expect(try files().count == 3)
            let second = try await open(relay, limits: limits)
            var kept: [Bool] = []
            for source in sources { kept.append(await second.open([source], inline: [:]).count == 1) }
            #expect(kept == [false, true, true])
        }
    }

    @Test func readingLeavesEveryFileUntouched() async throws {
        try await withFolder {
            let images = try await open(FakeRelay(image: try ImageFixture.picture()))
            await images.receive(try ImageFixture.html(Self.hero))
            await images.settle()
            func state() throws -> [URL: Date] {
                Dictionary(
                    uniqueKeysWithValues: try files().map { file in
                        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                        return (file, try #require(attributes[.modificationDate] as? Date))
                    })
            }
            let before = try state()
            for _ in 0..<5 { #expect(await images.open([Self.hero], inline: [:]).count == 1) }
            #expect(try state() == before)
        }
    }

    @Test func expiredImagesLeaveTheDiskOnTheNextSync() async throws {
        try await withFolder {
            let clock = FakeClock(Date(timeIntervalSince1970: 1_798_126_437))
            let relay = FakeRelay(image: try ImageFixture.picture())
            let images = try await open(relay, limits: CacheLimits(lifetime: 60), now: { clock.now })
            let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero]))
            await images.sync([thread])
            await images.settle()
            #expect(try files().count == 2)
            clock.advance(61)
            await images.sync([thread])
            await images.settle()
            #expect(try files().map(\.lastPathComponent) == ["index"])
            #expect(relay.fetched.count == 1)
        }
    }

    @Test func accountsCannotReadEachOthersFolders() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let first = try await open(relay)
            await first.receive(try ImageFixture.html(Self.hero))
            await first.settle()
            await first.close()
            let secret = try #require(secrets.saved.withLock { $0[Self.account] })
            secrets.saved.withLock { $0["other@example.org"] = secret }
            let other = try await open(relay, account: "other@example.org")
            #expect(await other.open([Self.hero], inline: [:]).isEmpty)
        }
    }

    @Test func retiringRemovesTheImagesAndTheirKey() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        let images = try await open(relay)
        await images.receive(try ImageFixture.html(Self.hero))
        await images.settle()
        try await images.retire()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
        #expect(await images.open([Self.hero], inline: [:]).isEmpty)
        let sent = relay.count
        await images.receive(try ImageFixture.html(Self.hero))
        await images.settle()
        #expect(relay.count == sent)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test(.timeLimit(.minutes(1))) func retiringDuringARequestLeavesNothingBehind() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let relay = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            for await _ in gate.stream { break }
        }
        let images = try await open(relay)
        await images.receive(try ImageFixture.html(Self.hero))
        for await _ in started.stream { break }
        async let retired: Void = images.retire()
        gate.continuation.finish()
        try await retired
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
    }

    @Test(arguments: [false, true]) func aCacheThatMovedAwayBelongsToWhoeverOpenedItLast(
        isOpenedAgain: Bool
    ) async throws {
        let cache = folder.appending(path: "cache")
        let moved = folder.appending(path: "moved")
        let home = PrivateImages.Home(account: Self.account, folder: cache, secrets: secrets)
        let images = try await PrivateImages.open(home, isNew: true, recipients: [], relay: nil)
        try FileManager.default.moveItem(at: cache, to: moved)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: moved)
        await #expect(throws: ImageStorageError.replaced) { try await images.skip(existing: []) }
        if isOpenedAgain {
            let next = PrivateImages.Home(account: Self.account, folder: moved, secrets: secrets)
            await (try await PrivateImages.open(next, recipients: [], relay: nil)).close()
            await #expect(throws: ImageStorageError.replaced) { try await images.skip(existing: []) }
            try FileManager.default.removeItem(at: cache)
            try FileManager.default.moveItem(at: moved, to: cache)
            await #expect(throws: ImageStorageError.replaced) { try await images.skip(existing: []) }
            await #expect(throws: ImageStorageError.replaced) { try await images.retire() }
        } else {
            try await images.retire()
        }
        #expect(FileManager.default.fileExists(atPath: cache.path) == isOpenedAgain)
        #expect(
            FileManager.default.fileExists(atPath: moved.appending(path: SealedImages.storeName).path) == !isOpenedAgain
        )
        #expect(secrets.saved.withLock { $0.count } == (isOpenedAgain ? 1 : 0))
        try FileManager.default.removeItem(at: folder)
    }

    @Test func aFailedRemovalCanBeTriedAgain() async throws {
        let images = try await open(nil)
        secrets.locked.withLock { $0 = true }
        await #expect(throws: ImageStorageError.locked) { try await images.retire() }
        #expect(secrets.saved.withLock { $0.count } == 1)
        secrets.locked.withLock { $0 = false }
        try await images.retire()
        #expect(secrets.saved.withLock { $0.isEmpty })
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    enum Doubt: CaseIterable { case missing, damaged, unreadable }

    @Test(arguments: Doubt.allCases) func aCacheWithoutAClearOwnerIsKeptAndReported(_ doubt: Doubt) async throws {
        let images = try await open(nil)
        let owner = store.appending(path: "owner")
        switch doubt {
        case .missing: try FileManager.default.removeItem(at: owner)
        case .damaged: try Data().write(to: owner)
        case .unreadable: try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: owner.path)
        }
        await #expect(throws: (any Error).self) { try await images.skip(existing: []) }
        await #expect(throws: (any Error).self) { try await images.retire() }
        #expect(try files().map(\.lastPathComponent) == ["index"])
        #expect(secrets.saved.withLock { $0.count } == 1)
        try await PrivateImages.erase(home())
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
    }

    @Test(arguments: [false, true]) func aLinkToAnotherAccountsCacheIsNeverFollowed(isOpenedAgain: Bool) async throws {
        let folders = ["first", "second"].map { folder.appending(path: $0) }
        let homes = zip(["first@example.org", "second@example.org"], folders).map { account, folder in
            PrivateImages.Home(account: account, folder: folder, secrets: secrets)
        }
        let first = try await PrivateImages.open(homes[0], isNew: true, recipients: [], relay: nil)
        let second = try await PrivateImages.open(homes[1], isNew: true, recipients: [], relay: nil)
        try FileManager.default.removeItem(at: folders[0])
        try FileManager.default.createSymbolicLink(at: folders[0], withDestinationURL: folders[1])
        await #expect(throws: ImageStorageError.replaced) { try await first.skip(existing: []) }
        if isOpenedAgain {
            try await PrivateImages.open(homes[0], recipients: [], relay: nil).retire()
        } else {
            try await first.retire()
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["second"])
        #expect(secrets.saved.withLock { Array($0.keys) } == ["second@example.org"])
        try await second.skip(existing: [])
        try FileManager.default.removeItem(at: folder)
    }

    enum Stranger: CaseIterable { case folder, linkedFolder, linkedFile, linkedStore, missingTarget }

    @Test(arguments: Stranger.allCases) func erasingLeavesOtherFilesAlone(_ stranger: Stranger) async throws {
        let images = try await open(nil)
        let other = folder.deletingLastPathComponent().appending(path: "other-\(UUID().uuidString)")
        let names = ["index", "owner", ".dat.nosync1", String(repeating: "e", count: 64), "notes.txt"]
        try FileManager.default.removeItem(at: stranger == .linkedStore ? store : folder)
        let place = stranger == .folder ? folder : other
        if stranger == .linkedFile { try Data([1]).write(to: other) }
        if ![.linkedFile, .missingTarget].contains(stranger) {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for name in names { try Data([1]).write(to: place.appending(path: name)) }
        }
        if stranger != .folder {
            let link = stranger == .linkedStore ? store : folder
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        }
        await #expect(throws: (any Error).self) { try await images.skip(existing: []) }
        try await PrivateImages.erase(home())
        #expect(secrets.saved.withLock { $0.isEmpty })
        #expect(FileManager.default.fileExists(atPath: folder.path) == (stranger == .folder))
        if stranger == .linkedFile {
            #expect(try Data(contentsOf: other) == Data([1]))
        } else if stranger != .missingTarget {
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: place.path)) == Set(names))
        }
        if stranger != .missingTarget { try FileManager.default.removeItem(at: place) }
    }

    @Test func aFileInPlaceOfTheCacheIsKeptAndBlocksNothing() async throws {
        let images = try await open(nil)
        try FileManager.default.removeItem(at: folder)
        try Data([1]).write(to: folder)
        try await images.retire()
        try await PrivateImages.erase(home())
        #expect(try Data(contentsOf: folder) == Data([1]))
        #expect(secrets.saved.withLock { $0.isEmpty })
        try FileManager.default.removeItem(at: folder)
    }

    @Test func openingNeverUsesALinkedStore() async throws {
        try await withFolder {
            let other = folder.appending(path: "other")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try Data([1]).write(to: other.appending(path: "index"))
            try FileManager.default.createSymbolicLink(at: store, withDestinationURL: other)
            await (try await open(nil)).close()
            #expect(try FileManager.default.contentsOfDirectory(atPath: other.path) == ["index"])
            #expect(try files().map(\.lastPathComponent) == ["index"])
        }
    }

    @Test func aReplacedStorageChangesNothing() throws {
        let secret = Data(repeating: 3, count: 32)
        let old = try SealedImages(folder: folder, secret: secret, account: Self.account)
        let next = try SealedImages(folder: folder, secret: secret, account: Self.account)
        try next.keep(ImageIndex())
        #expect(throws: ImageStorageError.replaced) { try old.keep(ImageIndex()) }
        #expect(throws: ImageStorageError.replaced) { try old.clear() }
        #expect(throws: ImageStorageError.replaced) { try old.write(Data([1]), as: old.name(for: Self.hero)) }
        #expect(try files().map(\.lastPathComponent) == ["index"])
        try FileManager.default.removeItem(at: folder)
    }

    @Test(.timeLimit(.minutes(1))) func openingWaitsForASaveInProgress() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = try FolderLease(signing: folder)
        let steps = Steps()
        try first.use {
            Thread.detachNewThread { [folder] in
                steps.list.withLock { $0.append("opening") }
                do { _ = try FolderLease(signing: folder) } catch { Issue.record(error) }
                steps.list.withLock { $0.append("signed") }
            }
            while steps.list.withLock(\.isEmpty) { Thread.sleep(forTimeInterval: 0.001) }
            Thread.sleep(forTimeInterval: 0.1)
            steps.list.withLock { $0.append("saved") }
        }
        while steps.list.withLock(\.count) < 3 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(steps.list.withLock { $0 } == ["opening", "saved", "signed"])
        #expect(throws: ImageStorageError.replaced) { try first.confirm() }
        try FileManager.default.removeItem(at: folder)
    }

    @Test func erasingWorksWithoutOpeningTheCache() async throws {
        let first = try await open(FakeRelay(image: try ImageFixture.picture()))
        await first.close()
        try await PrivateImages.erase(home())
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
        try await PrivateImages.erase(home())
    }

    @Test func aLockedKeychainStaysClosed() async throws {
        secrets.locked.withLock { $0 = true }
        await #expect(throws: ImageStorageError.locked) { try await open(nil) }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    enum Damage: CaseIterable { case missingIndex, unreadableIndex, missingKey, everything }

    @Test(arguments: Damage.allCases) func aLostRecordNeverReopensOldMail(_ damage: Damage) async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let old = try ImageFixture.thread(ImageFixture.message(1, [Self.hero]))
            let first = try await open(relay)
            try await first.skip(existing: [old])
            await first.close()
            let index = store.appending(path: "index")
            switch damage {
            case .missingIndex: try FileManager.default.removeItem(at: index)
            case .unreadableIndex:
                try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: index.path)
            case .missingKey: secrets.saved.withLock { $0 = [:] }
            case .everything:
                secrets.saved.withLock { $0 = [:] }
                try FileManager.default.removeItem(at: folder)
            }
            let second = try await open(relay, isNew: false)
            await second.sync([old])
            await second.settle()
            #expect(relay.isIdle)
            let later = "https://images.example/later.png"
            await second.sync([old, try ImageFixture.thread(ImageFixture.message(2, [later], date: .now))])
            await second.settle()
            #expect(relay.fetched == [later])
        }
    }

    @Test func anUnfinishedMessageContinuesWhereItStopped() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            relay.refuses.withLock { $0 = true }
            let sources = [Self.hero, Self.hero + "?2"]
            let thread = try ImageFixture.thread(ImageFixture.message(1, sources))
            func open(_ pacing: PrivateImages.Pacing) async throws -> PrivateImages {
                try await PrivateImages.open(
                    home(), isNew: true, recipients: [], relay: relay, schedule: FetchSchedule(roundSize: 1),
                    now: { .now }, pacing: pacing)
            }
            let first = try await open(.released)
            await first.sync([thread])
            await first.releaseRound()
            await first.settle()
            await first.close()
            #expect(relay.fetched.count == 1)
            let second = try await open(.timed { _, _ in await Task.yield() })
            await second.sync([thread])
            await second.settle()
            #expect(relay.fetched.sorted() == sources)
        }
    }

    @Test func nothingIsRequestedWhileTheRecordCannotBeSaved() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let images = try await open(relay)
            let old = try ImageFixture.thread(ImageFixture.message(1, [Self.hero]))
            try allowWriting(false)
            await #expect(throws: (any Error).self) { try await images.skip(existing: [old]) }
            let later = "https://images.example/later.png"
            let new = try ImageFixture.thread(ImageFixture.message(2, [later], date: .now))
            await images.sync([old, new])
            await images.settle()
            #expect(relay.isIdle)
            try allowWriting(true)
            await images.sync([old, new])
            await images.settle()
            #expect(relay.fetched == [later])
        }
    }

    private func allowWriting(_ allowed: Bool) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: allowed ? 0o700 : 0o500], ofItemAtPath: store.path)
    }

    private func paced(
        _ relay: any ImageRelay, _ pacing: PrivateImages.Pacing, roundSize: Int = 1
    ) async throws -> PrivateImages {
        try await PrivateImages.open(
            home(), isNew: true, recipients: [], relay: relay, schedule: FetchSchedule(roundSize: roundSize),
            now: { .now }, pacing: pacing)
    }

    @Test(.timeLimit(.minutes(1))) func quittingDuringARequestNeverRepeatsIt() async throws {
        try await withFolder {
            let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
            let stuck = FakeRelay(image: try ImageFixture.picture()) {
                started.continuation.yield()
                await Task { for await _ in gate.stream { break } }.value
            }
            let sources = [Self.hero, Self.hero + "?2"]
            let thread = try ImageFixture.thread(ImageFixture.message(1, sources, date: .now))
            let first = try await paced(stuck, .timed { _, _ in await Task.yield() })
            await first.sync([thread])
            for await _ in started.stream { break }
            let relay = FakeRelay(image: try ImageFixture.picture())
            let second = try await paced(relay, .timed { _, _ in await Task.yield() })
            await second.sync([thread])
            await second.settle()
            #expect(relay.fetched == [sources[1]])
            await second.close()
            await first.close()
            gate.continuation.finish()
        }
    }

    @Test func anAmbiguousFailureStaysFinalAfterReopening() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            relay.online.withLock { $0 = false }
            relay.failure.withLock { $0 = URLError(.networkConnectionLost) }
            let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
            for _ in 0..<3 {
                let images = try await open(relay)
                await images.sync([thread])
                await images.settle()
                await images.close()
                relay.online.withLock { $0 = true }
            }
            #expect(relay.fetched == [Self.hero])
        }
    }

    @Test func anImageThatCannotBeSavedIsNotRequestedAgain() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture()) { [store] in
                do {
                    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.path)
                } catch { Issue.record(error) }
            }
            let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
            let first = try await open(relay)
            await first.sync([thread])
            await first.settle()
            #expect(relay.fetched == [Self.hero])
            for _ in 0..<2 {
                try allowWriting(true)
                await first.sync([thread])
                await first.settle()
            }
            await first.close()
            try allowWriting(true)
            let second = try await open(relay)
            await second.sync([thread])
            await second.settle()
            #expect(relay.fetched == [Self.hero])
            try allowWriting(true)
        }
    }

    @Test func aRoundWaitsUntilItsRecordIsSaved() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let images = try await paced(relay, .released)
            let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
            await images.sync([thread])
            try allowWriting(false)
            await images.releaseRound()
            await images.settle()
            #expect(relay.isIdle)
            try allowWriting(true)
            await images.sync([thread])
            await images.releaseRound()
            await images.settle()
            #expect(relay.fetched == [Self.hero])
        }
    }

    @Test func anUnsavedBaselineIsSavedByTheNextSync() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let old = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
            try await open(relay).close()
            try FileManager.default.removeItem(at: store.appending(path: "index"))
            let recovered = try await open(relay)
            try allowWriting(false)
            await recovered.sync([old])
            try allowWriting(true)
            await recovered.sync([old])
            await recovered.close()
            let later = "https://images.example/later.png"
            let reopened = try await open(relay)
            await reopened.sync([old, try ImageFixture.thread(ImageFixture.message(2, [later], date: .now))])
            await reopened.settle()
            #expect(relay.fetched == [later])
        }
    }

    @Test func aClosedCacheCannotChangeItsSuccessor() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
            let old = try await open(relay)
            await old.close()
            let next = try await open(relay)
            try await next.skip(existing: [thread])
            await next.close()
            await #expect(throws: CancellationError.self) { try await old.skip(existing: []) }
            old.recognize(recipients: ["new@example.org"])
            await old.sync([])
            await old.protect(.strict)
            await old.erase()
            let reopened = try await open(relay)
            await reopened.sync([thread])
            await reopened.settle()
            #expect(relay.isIdle)
        }
    }

    @Test(.timeLimit(.minutes(1))) func erasingWaitsForAnOpeningCache() async throws {
        let slow = SlowSecrets(secrets)
        let home = PrivateImages.Home(account: Self.account, folder: folder, secrets: slow)
        async let opening = PrivateImages.open(home, isNew: true, recipients: [], relay: nil)
        for await _ in slow.started.stream { break }
        async let erasing: Void = PrivateImages.erase(home)
        for _ in 0..<200 { await Task.yield() }
        slow.gate.continuation.finish()
        let opened = try await opening
        try await erasing
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
        await #expect(throws: ImageStorageError.replaced) { try await opened.skip(existing: []) }
        try await opened.retire()
    }

    @Test(.timeLimit(.minutes(1))) func anOldHandleCannotEraseACacheThatIsOpening() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let alias = "alias@example.net"
            let old = try await open(relay)
            await old.sync([try ImageFixture.thread(ImageFixture.message(1, [], deliveredTo: alias))])
            await old.close()
            let slow = SlowSecrets(secrets)
            let home = PrivateImages.Home(account: Self.account, folder: folder, secrets: slow)
            async let opening = PrivateImages.open(
                home, recipients: [], relay: relay, now: { .now }, pacing: .timed { _, _ in await Task.yield() })
            for await _ in slow.started.stream { break }
            async let retiring: Void = old.retire()
            for _ in 0..<200 { await Task.yield() }
            slow.gate.continuation.finish()
            let next = try await opening
            do {
                try await retiring
                Issue.record("The old handle removed a newer cache")
            } catch ImageStorageError.replaced { #expect(try !files().isEmpty) }
            #expect(try files().map(\.lastPathComponent) == ["index"])
            #expect(secrets.saved.withLock { $0.count } == 1)
            await next.sync([
                try ImageFixture.thread(
                    ImageFixture.message(2, ["https://images.example/\(alias)/card.png", Self.hero]))
            ])
            await next.settle()
            #expect(relay.fetched == [Self.hero])
        }
    }

    @Test func everySpellingOfAFolderSharesOneLease() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appending(path: "link")
        let real = folder.appending(path: "Real")
        try FileManager.default.createDirectory(
            at: real.appending(path: "Inner"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: real.appending(path: "Inner"))
        let spellings = [
            "Real/Caf\u{e9}/two", "link/../Caf\u{e9}/two", "Real/Inner/../Cafe\u{301}/TWO", "real/caf\u{e9}/two",
        ]
        .map { folder.appending(path: $0) }
        let before = spellings.map(FolderLease.path)
        try FileManager.default.createDirectory(at: spellings[0], withIntermediateDirectories: true)
        #expect(Set(before + spellings.map(FolderLease.path)).count == 1)
        #expect(FolderLease.path(of: real.appending(path: "Caf\u{e9}")) != before[0])
        #expect(FolderLease.path(of: link.appending(path: "Caf\u{e9}/two")) != before[0])
        let linked = FolderLease.path(of: link)
        try FileManager.default.removeItem(at: link)
        #expect(FolderLease.path(of: link) == linked)
        try FileManager.default.removeItem(at: folder)
    }

    @Test(arguments: [false, true]) func learnedAddressesSurviveReopening(hadRelay: Bool) async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let toAlias = ImageFixture.message(1, [], deliveredTo: "alias@example.net", date: .now)
            let named = ImageFixture.message(2, ["https://images.example/alias@example.net/card.png"], date: .now)
            let first = try await open(hadRelay ? relay : nil)
            await first.sync([try ImageFixture.thread(toAlias)])
            await first.close()
            let second = try await open(relay)
            await second.sync([try ImageFixture.thread(named)])
            await second.settle()
            #expect(relay.isIdle)
        }
    }

    @Test func aFullRecordStillFitsOnDisk() throws {
        let storage = try SealedImages(folder: folder, secret: Data(repeating: 3, count: 32), account: Self.account)
        let names = Set((0..<64).map { storage.name(for: "https://images.example/\($0).png") })
        let now = Date.now
        let mail = (0..<8_192).map { MailLedger.Arrival(token: storage.name(for: "mail \($0)"), date: now) }
        var ledger = MailLedger()
        for arrival in mail {
            ledger.admit(arrival, wanting: names.union([storage.name(for: arrival.token)]), at: now)
        }
        for index in 0..<504 {
            let name = storage.name(for: mail[index].token)
            ledger.claim([name], at: now)
            ledger.resolve(name, as: .unsent, at: now, retries: [.seconds(900)])
        }
        ledger.claim(Set((0..<32_768).map { storage.name(for: "asked \($0)") }), at: now)
        ledger = try JSONDecoder().decode(MailLedger.self, from: JSONEncoder().encode(ledger))
        let images = names.map { ImageCache.Entry(name: $0, bytes: 4_000_000, stored: now) }
        let addresses = Set((0..<ImageShelf.addressLimit).map { "reader+\($0)@example.org" })
        #expect(throws: Never.self) {
            try storage.keep(ImageIndex(images: images, mail: ledger, addresses: addresses))
        }
        #expect(mail.count { ledger.standing(of: $0) == .retrying } == 32_768 / 65)
        ledger.start(
            after: (0..<55_000).map { MailLedger.Arrival(token: storage.name(for: "old \($0)"), date: now) },
            since: now, at: now)
        #expect(throws: Never.self) { try storage.keep(ImageIndex(mail: ledger)) }
        try FileManager.default.removeItem(at: folder)
    }

    @Test func onlyTheNewestCacheMayAskOrErase() async throws {
        let relay = FakeRelay(image: try ImageFixture.picture())
        relay.online.withLock { $0 = false }
        relay.failure.withLock { $0 = URLError(.networkConnectionLost) }
        let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
        let old = try await open(relay)
        let next = try await open(relay)
        for images in [old, next, old] {
            await images.sync([thread])
            await images.settle()
        }
        #expect(relay.fetched == [Self.hero])
        await old.close()
        await #expect(throws: ImageStorageError.replaced) { try await old.retire() }
        #expect(try files().map(\.lastPathComponent) == ["index"])
        #expect(secrets.saved.withLock { $0.count } == 1)
        try await next.retire()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
    }

    @Test(arguments: [false, true]) func mailMissingFromTheFirstSyncAfterALossStaysSkipped(keyToo: Bool) async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            relay.online.withLock { $0 = false }
            relay.failure.withLock { $0 = URLError(.networkConnectionLost) }
            let thread = try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: .now))
            let first = try await open(relay)
            await first.sync([thread])
            await first.settle()
            await first.close()
            try FileManager.default.removeItem(at: store.appending(path: "index"))
            if keyToo { secrets.saved.withLock { $0 = [:] } }
            let second = try await open(relay, isNew: false)
            for threads in [[], [thread]] {
                await second.sync(threads)
                await second.settle()
            }
            #expect(relay.fetched == [Self.hero])
        }
    }

    @Test(.timeLimit(.minutes(1))) func aMessageThatMeetsAFailingRequestNeedsNoRecord() async throws {
        try await withFolder {
            let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
            let relay = FakeRelay(image: try ImageFixture.picture()) {
                started.continuation.yield()
                await Task { for await _ in gate.stream { break } }.value
            }
            relay.online.withLock { $0 = false }
            relay.failure.withLock { $0 = URLError(.networkConnectionLost) }
            let threads = try [1, 2].map { try ImageFixture.thread(ImageFixture.message($0, [Self.hero], date: .now)) }
            let first = try await paced(relay, .timed { _, _ in await Task.yield() })
            await first.sync([threads[0]])
            for await _ in started.stream { break }
            try allowWriting(false)
            await first.sync(threads)
            gate.continuation.finish()
            await first.settle()
            await first.close()
            try allowWriting(true)
            let second = try await open(relay)
            await second.sync(threads)
            await second.settle()
            #expect(relay.fetched == [Self.hero])
        }
    }

    @Test func reopeningNeverAddsAttempts() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            relay.online.withLock { $0 = false }
            let clock = FakeClock(.now)
            let thread = try ImageFixture.thread(
                ImageFixture.message(1, [Self.hero, Self.hero + "?2"], date: clock.now))
            for _ in 0..<6 {
                let images = try await open(relay, now: { clock.now })
                await images.sync([thread])
                await images.settle()
                await images.close()
                clock.advance(86_401)
            }
            #expect(relay.fetched.count == 2 * (1 + FetchSchedule().retries.count))
        }
    }

    @Test func reopeningDoesNotResetRetries() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            relay.online.withLock { $0 = false }
            let thread = try ImageFixture.thread(
                ImageFixture.message(1, [Self.hero, Self.hero + "?2"], date: .now))
            for _ in 0..<4 {
                let images = try await paced(relay, .released)
                await images.sync([thread])
                await images.releaseRound()
                await images.settle()
                await images.close()
            }
            #expect(relay.fetched.sorted() == [Self.hero, Self.hero + "?2"])
        }
    }

    @Test func anAliasStaysLearnedAfterItLeavesTheAccount() async throws {
        try await withFolder {
            let relay = FakeRelay(image: try ImageFixture.picture())
            let alias = "alias@example.net"
            let named = ImageFixture.message(2, ["https://images.example/\(alias)/card.png"], date: .now)
            func open(_ recipients: [String]) async throws -> PrivateImages {
                try await PrivateImages.open(home(), isNew: true, recipients: recipients, relay: relay)
            }
            let first = try await open([alias])
            try await first.skip(existing: [try ImageFixture.thread(ImageFixture.message(1, [], deliveredTo: alias))])
            await first.close()
            #expect(await (try await open([])).report(for: named)?.summary.personal == 1)
        }
    }

    @Test func aFloodOfAddressesCannotPushOutAKnownOne() async throws {
        try await withFolder {
            let alias = "alias@example.net"
            let named = ImageFixture.message(2, ["https://images.example/\(alias)/card.png"], date: .now)
            let late = "late@example.net"
            let own = ImageFixture.message(
                3, ["https://images.example/\(late)/card.png"], deliveredTo: late, date: .now)
            func addressed(_ address: String, _ id: Int) throws -> MailThread {
                try ImageFixture.thread(ImageFixture.message(id, [], deliveredTo: address))
            }
            let relay = FakeRelay(image: try ImageFixture.picture())
            let first = try await self.open(relay)
            try await first.skip(existing: [try addressed(alias, 10)])
            try await first.skip(
                existing: try (0..<ImageShelf.addressLimit).map { try addressed("\($0)@example.net", 100 + $0) })
            await first.close()
            let second = try await self.open(relay)
            await second.sync([try ImageFixture.thread(named), try ImageFixture.thread(own)])
            await second.settle()
            #expect(relay.isIdle)
        }
    }

    @Test func expiredImagesLeaveTheDiskWithoutARelay() async throws {
        try await withFolder {
            let clock = FakeClock(.now)
            let first = try await open(FakeRelay(image: try ImageFixture.picture()), now: { clock.now })
            await first.sync([try ImageFixture.thread(ImageFixture.message(1, [Self.hero], date: clock.now))])
            await first.settle()
            await first.close()
            let second = try await open(nil, now: { clock.now })
            #expect(try files().count == 2)
            clock.advance(31 * 86_400)
            await second.sync([])
            #expect(try files().map(\.lastPathComponent) == ["index"])
        }
    }

    @Test func aFolderNamedLikeTheIndexIsLeftAlone() async throws {
        try await withFolder {
            let kept = store.appending(path: "index/keep")
            try FileManager.default.createDirectory(
                at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: kept)
            await #expect(throws: (any Error).self) { try await open(nil) }
            #expect(FileManager.default.fileExists(atPath: kept.path))
        }
    }

    @Test func aFolderThatCannotBeRemovedStillLosesItsKey() async throws {
        let parent = folder
        let home = PrivateImages.Home(
            account: Self.account, folder: parent.appending(path: "images"), secrets: secrets)
        let images = try await PrivateImages.open(home, recipients: [], relay: nil)
        await images.close()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        await #expect(throws: (any Error).self) { try await PrivateImages.erase(home) }
        #expect(secrets.saved.withLock { $0.isEmpty })
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try FileManager.default.removeItem(at: parent)
    }

    @Test(.timeLimit(.minutes(1))) func aRelayThatNeverAnswersCannotDelayErasure() async throws {
        let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let relay = FakeRelay(image: try ImageFixture.picture()) {
            started.continuation.yield()
            await Task { for await _ in gate.stream { break } }.value
        }
        let images = try await open(relay)
        await images.receive(try ImageFixture.html(Self.hero))
        for await _ in started.stream { break }
        try await images.retire()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(secrets.saved.withLock { $0.isEmpty })
        gate.continuation.finish()
        for _ in 0..<200 { await Task.yield() }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test(.timeLimit(.minutes(1))) func aForgottenAccountWritesNothingMore() async throws {
        try await withFolder {
            let (gate, started) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
            let relay = FakeRelay(image: try ImageFixture.picture()) {
                started.continuation.yield()
                await Task { for await _ in gate.stream { break } }.value
            }
            var images: PrivateImages? = try await open(relay)
            await images?.receive(try ImageFixture.html(Self.hero))
            for await _ in started.stream { break }
            images = nil
            gate.continuation.finish()
            try await Task.sleep(for: .milliseconds(100))
            #expect(try files().map(\.lastPathComponent) == ["index"])
        }
    }

    @Test func aSmallRenderingBudgetDoesNotCondemnAnImage() async throws {
        try await withFolder {
            let picture = try ImageFixture.picture()
            let html = try ImageFixture.html(Self.hero)
            let images = try await open(FakeRelay(image: picture))
            await images.receive(html)
            await images.settle()
            let shown = await images.open(html.images, inline: [:]) { sources, _, stored in
                #expect(await stored(sources[0], 1) == nil)
                return [:]
            }
            #expect(shown.isEmpty)
            #expect(await images.summary(for: html).ready == 1)
        }
    }
}
