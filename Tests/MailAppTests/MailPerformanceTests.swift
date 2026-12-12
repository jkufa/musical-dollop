import Foundation
import MailCore
import Testing

@testable import MailApp

@MainActor
struct MailPerformanceTests {
    private struct Timing: Encodable {
        let samples: Int
        let medianMS: Double
        let maximumMS: Double
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELIGHT_BENCHMARK"] == "1"))
    func measureInteractions() async throws {
        var timings: [String: Timing] = [:]
        func measure(_ name: String, count: Int = 11, run: (Int) async throws -> Void) async rethrows {
            var samples: [Double] = []
            for index in 0...count {
                let start = ContinuousClock.now
                try await run(index)
                let elapsed = start.duration(to: .now)
                if index > 0 { samples.append(elapsed / .milliseconds(1)) }
            }
            samples.sort()
            timings[name] = Timing(samples: count, medianMS: samples[count / 2], maximumMS: samples[count - 1])
        }

        let app = TestWindow()
        defer { app.close() }
        let workspace = app.workspace
        func layout() {
            app.host.needsLayout = true
            app.host.layoutSubtreeIfNeeded()
        }
        await measure("toggleLargeSample", count: 5) { _ in
            workspace.run(.samples)
            await workspace.session.sampleTask?.value
            layout()
            workspace.run(.samples)
            layout()
        }
        workspace.run(.samples)
        await workspace.session.sampleTask?.value
        workspace.select(4455)
        layout()
        try #require(workspace.inbox.threads.count == 10_000)
        await measure("nextThread", count: 31) { _ in
            workspace.run(.next)
            layout()
        }
        await measure("settleAndUndo") { _ in
            workspace.run(.settle)
            layout()
            workspace.run(.undo)
            layout()
        }
        await measure("toggleZen") { _ in
            workspace.run(.zen)
            layout()
        }
        await measure("density") { _ in
            workspace.run(.density)
            layout()
        }
        await measure("paletteOpenClose") { _ in
            workspace.togglePalette()
            layout()
            workspace.togglePalette()
            layout()
        }
        await measure("replyFold") { _ in
            workspace.run(.reply)
            layout()
            workspace.run(.fold)
            layout()
        }
        workspace.run(.reply)
        workspace.finishDraft(nil)
        workspace.run(.search)
        layout()
        for (name, terms) in [("search", ["pro", "proof"]), ("localizedSearch", ["café", "zoë"])] {
            await measure(name) { index in
                workspace.filter(terms[index % 2])
                await workspace.session.searchTask?.value
                layout()
            }
            try #require(workspace.session.mail.search == terms[1])
            try #require(!workspace.inbox.threads.isEmpty)
        }
        workspace.filter("")
        workspace.select(5432)
        layout()
        for count in [0, 20, 100, 500] {
            while workspace.drafts.count < count {
                var draft = Draft(space: .work)
                draft.recipient = "synthetic@example.com"
                draft.body = "Sample draft text"
                _ = workspace.library.start(draft)
            }
            workspace.showPalette()
            layout()
            await measure("palette_\(count)", count: 7) { index in
                workspace.query = index.isMultiple(of: 2) ? "draft" : "sample"
                layout()
            }
            try #require(workspace.results.count >= count)
            workspace.togglePalette()
            layout()
        }

        let local = URL.currentDirectory().appending(path: ".local")
        let folder = local.appending(path: "tests/" + UUID().uuidString)
        let file = DraftFile(url: folder.appending(path: "drafts.json"))
        let database = try MailDatabase(url: folder.appending(path: "test.sqlite"))
        var draft = Draft(space: .work)
        draft.recipient = "synthetic@example.com"
        draft.body = "Sample text"
        try await measure("saveText") { _ in try file.save([draft]) }
        try draft.attach(name: "sample.bin", data: Data(repeating: 49, count: 5_000_000))
        try await measure("saveWithAttachment", count: 7) { index in
            draft.caret = index
            try file.save([draft])
        }
        try #require(try file.load() == [draft])
        try await measure("enqueueAndRecall", count: 5) { _ in
            let delivery = try database.enqueue(draft, due: .distantFuture)
            _ = try database.recall(delivery, in: .work)
        }
        try #require(try database.recovered(in: .work) == [draft])
        try FileManager.default.removeItem(at: folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(timings).write(to: local.appending(path: "performance.json"), options: .atomic)
    }
}
