import SwiftUI

switch LabCommand(CommandLine.arguments) {
case .preview: PreviewApp.main()
case .window: PrivacyLabApp.main()
case .headless(let work):
    Task {
        exit(await work())
    }
    RunLoop.main.run()
}
