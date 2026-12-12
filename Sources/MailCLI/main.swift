import Foundation
import MailCore

enum CLI {
    static func run() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2, let space = MailSpace.allCases.first(where: { $0.rawValue.lowercased() == args[1] })
        else { usage() }
        do {
            let url = URL.currentDirectory().appending(path: ".local/sample.sqlite")
            let database = try MailDatabase(url: url)
            switch args[0] {
            case "sync":
                let count = try database.sync(SampleSource(), in: space)
                output("Applied \(count) changes")
            case "search":
                let results = try database.threads(in: space, matching: args.dropFirst(2).joined(separator: " "))
                output("\(results.count) matching threads")
            case "status":
                let count = try database.threads(in: space).count
                let cursor = try database.cursor(in: space)
                let filed = try database.placements(in: space).filter { $0.destination != .inbox }.count
                let pending = try database.pending(in: space).count
                output(
                    "\(space.rawValue) · \(count) threads · revision \(cursor) · \(filed) filed · \(pending) pending")
            default: usage()
            }
        } catch {
            output("Mailbox operation failed.")
            exit(1)
        }
    }

    private static func usage() -> Never {
        output("Usage: delight-mail sync|status|search work|personal [query]")
        exit(2)
    }

    private static func output(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }
}

CLI.run()
