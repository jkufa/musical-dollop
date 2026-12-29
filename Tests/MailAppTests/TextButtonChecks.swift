import AppKit
import Testing

@testable import MailApp

struct TextButton {
    let control: SheetControl
    let frame: CGRect
}

extension NSView {
    private static let ringWidth: CGFloat = 3.5

    private var descendants: [NSView] { [self] + subviews.flatMap(\.descendants) }

    private var ringShapes: [NSView] {
        descendants.filter { $0.subviews.isEmpty && !$0.focusRingMaskBounds.isEmpty }
    }

    func historyButton(_ suffix: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> TextButton {
        let window = try #require(self.window, sourceLocation: sourceLocation)
        let leafControls = descendants.lazy.filter { $0.subviews.isEmpty && !$0.bounds.isEmpty }
            .compactMap { $0.enclosingControl(named: suffix) }
        let button = try #require(leafControls.first, "No button named “…\(suffix)”", sourceLocation: sourceLocation)
        return TextButton(control: button, frame: convert(window.convertFromScreen(button.frame), from: nil))
    }

    private func enclosingControl(named suffix: String) -> SheetControl? {
        guard let window else { return nil }
        let center = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        return sequence(first: self, next: \.superview).lazy
            .compactMap { view in (view.accessibilityHitTest(center) as? NSObject).map(SheetControl.init) }
            .first { control in control.name.hasSuffix(suffix) }
    }

    func checkShapeOfFocusRing(
        around control: CGRect, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> CGRect {
        let middle = CGPoint(x: control.midX, y: control.midY)
        let shape = try #require(
            ringShapes.first { shape in convert(shape.bounds, from: shape).contains(middle) },
            "No SwiftUI focus ring", sourceLocation: sourceLocation)
        let mask = shape.focusRingMaskBounds
        try #require(mask.width.isFinite && !mask.isEmpty, "The ring has no shape", sourceLocation: sourceLocation)
        let ring = convert(mask, from: shape)
        let drawn = ring.insetBy(dx: -Self.ringWidth, dy: -Self.ringWidth)
        let image = try SurfaceImage(self)
        let backing = image.color(at: CGPoint(x: control.midX, y: control.minY + 3))
        func hasInk(_ area: CGRect) -> Bool {
            image.strongestColor(in: area, on: backing).differs(from: backing, by: 24)
        }
        let ink = stride(from: control.minX, to: control.maxX, by: 0.5).filter { left in
            hasInk(CGRect(x: left, y: control.minY + 3, width: 0.5, height: control.height - 6))
        }
        let first = try #require(ink.first, sourceLocation: sourceLocation)
        let last = try #require(ink.last, sourceLocation: sourceLocation) + 0.5
        #expect(control.height >= 28, sourceLocation: sourceLocation)
        #expect(
            first - ring.minX >= 3 && ring.maxX - last >= 3, "\(first)–\(last) in \(ring)",
            sourceLocation: sourceLocation)
        #expect(shape.roundsFocusRing(in: mask), sourceLocation: sourceLocation)
        let above = CGRect(x: drawn.minX, y: drawn.minY, width: drawn.width, height: control.minY - drawn.minY)
        let below = CGRect(x: drawn.minX, y: control.maxY, width: drawn.width, height: drawn.maxY - control.maxY)
        let left = CGRect(
            x: drawn.minX, y: drawn.minY, width: max(control.minX - drawn.minX, 0), height: drawn.height)
        let right = CGRect(
            x: control.maxX, y: drawn.minY, width: max(drawn.maxX - control.maxX, 0), height: drawn.height)
        let neighbors = [above, below, left, right].filter { !$0.isEmpty && hasInk($0) }
        #expect(neighbors.isEmpty, "The ring covers a neighbor in \(neighbors)", sourceLocation: sourceLocation)
        return drawn
    }

    private func roundsFocusRing(in mask: CGRect) -> Bool {
        let image = NSImage(size: mask.size, flipped: false) { _ in
            NSGraphicsContext.current?.cgContext.translateBy(x: -mask.minX, y: -mask.minY)
            self.drawFocusRingMask()
            return true
        }
        guard let bitmap = image.tiffRepresentation.flatMap(NSBitmapImageRep.init) else { return false }
        func filled(_ column: Int) -> Bool { (bitmap.colorAt(x: column, y: 0)?.alphaComponent ?? 0) > 0.5 }
        return !filled(0) && filled(bitmap.pixelsWide / 2)
    }
}
