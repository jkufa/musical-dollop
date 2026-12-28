import Foundation
import PrivacyParties

enum LabCommand {
    case window
    case preview
    case headless(@Sendable () async -> Int32)

    init(_ arguments: [String]) {
        let preview = Bundle.main.object(forInfoDictionaryKey: "DelightPrivacyPreview") as? Bool == true
        switch arguments.dropFirst().first {
        case nil: self = preview ? .preview : .window
        case "preview": self = .preview
        case "validate-relay":
            self = .headless {
                await Self.report {
                    guard arguments.count == 3 else { throw RelayConfiguration.Invalid(description: "Choose a file.") }
                    _ = try RelayConfiguration(file: URL(filePath: arguments[2]))
                }
            }
        case "party":
            self = .headless {
                await Self.report {
                    let role = Data((arguments.dropFirst(2).first ?? "").utf8)
                    try await PartyService.run(JSONDecoder().decode(PartyRole.self, from: role))
                }
            }
        case "client": self = .headless { await Self.report { try await ReaderClient.serve() } }
        case "demo":
            let output = arguments.dropFirst(2).first.map { URL(filePath: $0) }
            self = .headless { await Self.demonstrate(output) }
        case _ where preview: self = .preview
        default:
            self = .headless {
                Self.write("Usage: PrivacyLab [preview [--relay FILE] | demo [report.json]]\n", to: .standardError)
                return 2
            }
        }
    }

    nonisolated static func write(_ text: String, to handle: FileHandle = .standardOutput) {
        handle.write(Data(text.utf8))
    }

    private nonisolated static func report(_ work: () async throws -> Void) async -> Int32 {
        do {
            try await work()
            return 0
        } catch {
            write("\(error)\n", to: .standardError)
            return 1
        }
    }

    private nonisolated static func demonstrate(_ output: URL?) async -> Int32 {
        do {
            let report = try await Referee.run(executable: Demo.executable)
            write(report.text)
            if let output {
                try report.json.write(to: output, options: .atomic)
                write("\nEvidence: \(output.path)\n")
            }
            return report.passed ? 0 : 1
        } catch {
            write("The demo couldn’t finish. \(error)\n", to: .standardError)
            return 1
        }
    }
}
