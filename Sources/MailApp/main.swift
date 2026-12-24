import SwiftUI

if Launch.isFocusLab(
    arguments: CommandLine.arguments, identifier: Bundle.main.bundleIdentifier,
    bundleName: Bundle.main.bundleURL.lastPathComponent,
    marked: Bundle.main.object(forInfoDictionaryKey: "DelightFocusLab") as? Bool == true)
{
    FocusLabApp.main()
} else {
    DelightApp.main()
}
