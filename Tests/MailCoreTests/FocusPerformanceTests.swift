import Foundation
import MailCore
import Testing

struct FocusPerformanceTests {
    private enum Scenario: String, CaseIterable, FocusClassifier {
        case serial, burst, outage, slow

        var count: Int {
            switch self {
            case .serial, .burst: 100
            case .outage: 80
            case .slow: 12
            }
        }

        func classify(_ request: FocusRequest) async throws -> FocusPrediction {
            if self == .outage { throw FocusFailure.offline }
            try await Task.sleep(for: self == .slow ? .seconds(6) : .milliseconds(10))
            return FocusPrediction(category: request.categories.first, importance: 0.02)
        }
    }

    private struct Report: Encodable {
        let scope: String
        let os: String
        let scenarios: [String: Metrics]
        let overall: Metrics
        let recovery: Recovery
    }

    private struct Recovery: Encodable {
        let rechecked: Int
        let suggested: Int
        let stillVisible: Int
        let elapsedMS: Double
    }

    private struct Recheck: FocusClassifier {
        func classify(_ request: FocusRequest) async throws -> FocusPrediction {
            try await Task.sleep(for: .milliseconds(75))
            return FocusPrediction(category: request.categories.first, importance: 0.02)
        }
    }

    private struct Metrics: Encodable {
        let arrivals: Int
        let categorized: Int
        let missesAt1s: Int
        let missesAt2s: Int
        let fallbackRate: Double
        let deadlineFallbackRate: Double
        let commitsAfter5s: Int
        let p95MS: Double
        let p99MS: Double

        init(_ decisions: [FocusDiagnostic], expected: Int) throws {
            let times = decisions.compactMap(\.elapsedMS).sorted()
            try #require(!times.isEmpty)
            let valid = decisions.filter { $0.reason == .model && $0.failure == nil }.compactMap(\.elapsedMS)
            arrivals = expected
            categorized = decisions.count(where: \.categorized)
            missesAt1s = expected - valid.count { $0 <= 1_000 }
            missesAt2s = expected - valid.count { $0 <= 2_000 }
            fallbackRate = Double(decisions.count { $0.reason == .fallback }) / Double(expected)
            deadlineFallbackRate = Double(decisions.count { $0.failure == .timeout }) / Double(expected)
            commitsAfter5s = times.count { $0 > 5_000 }
            p95MS = times[(times.count * 95 - 1) / 100]
            p99MS = times[(times.count * 99 - 1) / 100]
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELIGHT_BENCHMARK"] == "1"))
    func measureSyntheticFocus() async throws {
        let local = URL.currentDirectory().appending(path: ".local")
        let folder = local.appending(path: "tests/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
        }
        var metrics: [String: Metrics] = [:]
        var combined: [FocusDiagnostic] = []
        var recovery: Recovery?
        for scenario in Scenario.allCases {
            let url = folder.appending(path: scenario.rawValue + ".sqlite")
            let runner = try FocusRunner(url: url, space: .work, categories: ["Digest"])
            let mail = (1...scenario.count).map { index in
                FocusMessage(
                    id: "sample-\(index)", threadID: "thread-\(index)", sender: "Sample",
                    address: "sample@example.invalid", subject: "Daily summary", text: "Sample report \(index)")
            }
            if scenario == .serial {
                for message in mail { _ = try await runner.ingest([message], using: scenario) }
            } else {
                _ = try await runner.ingest(mail, using: scenario)
            }
            let events = await runner.diagnostics
            #expect(events.count == scenario.count)
            let result = try Metrics(events, expected: scenario.count)
            #expect(result.commitsAfter5s == 0)
            switch scenario {
            case .serial, .burst:
                #expect(result.missesAt1s <= 5)
                #expect(result.missesAt2s <= 1)
            case .slow:
                #expect(result.deadlineFallbackRate == 1)
                #expect(!events.contains { !$0.inFocus })
            case .outage:
                #expect(result.missesAt1s == scenario.count)
                #expect(!events.contains { !$0.inFocus })
                let start = ContinuousClock.now
                let inbox = try await runner.recover(using: Recheck())
                let elapsed = (ContinuousClock.now - start) / .milliseconds(1)
                let retried = await runner.diagnostics.filter { $0.phase == .recovery && $0.failure == nil }
                let outcome = Recovery(
                    rechecked: retried.count, suggested: inbox.offer?.threadIDs.count ?? 0,
                    stillVisible: inbox.items.count(where: \.inFocus), elapsedMS: elapsed)
                #expect(outcome.rechecked == scenario.count)
                #expect(outcome.suggested == scenario.count)
                #expect(outcome.stillVisible == scenario.count)
                recovery = outcome
            }
            metrics[scenario.rawValue] = result
            combined += events
        }
        let total = Scenario.allCases.map(\.count).reduce(0, +)
        let report = try Report(
            scope: """
                Synthetic MailCore only. Elapsed time starts at ingest and includes queueing and SQLite commits. \
                Serial and burst use a 10 ms fake classifier. Outage fails immediately, slow sleeps for six seconds. \
                Recovery reports wall time for 80 sequential 75 ms retries separately from arrivals. \
                Percentiles include fallbacks. Misses include failures, uncertainty and missing decisions. \
                Excludes provider sync, real inference and UI rendering.
                """,
            os: ProcessInfo.processInfo.operatingSystemVersionString,
            scenarios: metrics, overall: Metrics(combined, expected: total), recovery: #require(recovery))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: local.appending(path: "focus-performance.json"), options: .atomic)
    }
}
