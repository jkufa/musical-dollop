import AppKit
import SwiftUI

enum Density: String, CaseIterable {
    case comfortable = "Comfortable"
    case compact = "Compact"
}

struct MailTheme: Equatable {
    let density: Density

    var previewLines: Int { density == .compact ? 1 : 2 }
    var rowInset: CGFloat { 16 }
    var rowVerticalPadding: CGFloat { density == .compact ? 7 : 12 }
    var readerInset: CGFloat { 28 }
    var composerWidth: CGFloat { 550 }
    var editorFont: NSFont { .preferredFont(forTextStyle: .title3) }
    var readerWidth: CGFloat { 680 }
    var toastWidth: CGFloat { 455 }
    var toastBottomInset: CGFloat { 72 }
    var toolbarHeight: CGFloat { 48 }
    var senderFont: Font { .body.weight(.semibold) }
    var listSubjectFont: Font { .body }
    var previewFont: Font { .callout }
    var metadataFont: Font { .subheadline }
    var subjectFont: Font { .title2.weight(.semibold) }
    var messageFont: Font { .system(.title3) }
    var messagePointSize: CGFloat { NSFont.preferredFont(forTextStyle: .title3).pointSize }
}

extension EnvironmentValues {
    @Entry var mailTheme = MailTheme(density: .comfortable)
}
