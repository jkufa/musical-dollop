import AppKit

extension NSScrollView {
    static let willNavigateReader = Notification.Name("Delight.willNavigateReader")
    static let didNavigateReader = Notification.Name("Delight.didNavigateReader")
    static let readerStepKey = "step"

    func beginReaderNavigation(steppingBy step: CGFloat? = nil) {
        NotificationCenter.default.post(
            name: Self.willNavigateReader, object: self, userInfo: step.map { [Self.readerStepKey: $0] })
    }

    func scrollsReader(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let clip = contentView
        let line: CGFloat = 40
        let page = max(line, clip.bounds.height - line)
        let distance: CGFloat? =
            switch (event.keyCode, modifiers) {
            case (125, []): line
            case (126, []): -line
            case (49, []), (121, []): page
            case (49, .shift), (116, []): -page
            case (115, []), (126, .command): -clip.documentRect.height
            case (119, []), (125, .command): clip.documentRect.height
            default: nil
            }
        guard let distance else { return false }
        beginReaderNavigation(steppingBy: abs(distance) < clip.documentRect.height ? distance : nil)
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: distance)).origin)
        reflectScrolledClipView(clip)
        NotificationCenter.default.post(name: Self.didNavigateReader, object: self)
        return true
    }
}
