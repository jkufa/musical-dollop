import AppKit
import Testing

@MainActor
struct SheetControl {
    private let element: AnyObject

    init(_ element: NSObject) { self.element = element }

    static func all(in element: Any) -> [SheetControl] {
        guard let element = element as? NSObject else { return [] }
        let control = SheetControl(element)
        return [control] + (control.element.accessibilityChildren?() ?? []).flatMap(all)
    }

    var text: String {
        let value = #selector(NSAccessibilityProtocol.accessibilityValue)
        guard element.responds(to: value) else { return "" }
        return element.perform(value)?.takeUnretainedValue() as? String ?? ""
    }
    var view: NSView? { (element as? NSCell)?.controlView ?? element as? NSView }
    var role: NSAccessibility.Role? { element.accessibilityRole?() }
    var isSwitch: Bool { element.accessibilitySubrole?() == .switch }
    var isEnabled: Bool { element.isAccessibilityEnabled?() == true }
    var isFocused: Bool { element.isAccessibilityFocused?() == true }
    var isOn: Bool { value == 1 }
    var frame: NSRect { element.accessibilityFrame?() ?? .zero }
    var name: String {
        let names = [element.accessibilityLabel?(), element.accessibilityTitle?()]
        return names.lazy.compactMap(\.self).first { !$0.isEmpty } ?? ""
    }

    private var value: Int? { element.value?(forKey: "accessibilityValue") as? Int }

    func matches(_ other: SheetControl) -> Bool { element === other.element }

    func press(sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(isEnabled, "\(summary) is disabled", sourceLocation: sourceLocation)
        if let control = view as? NSControl { return control.performClick(nil) }
        let pressed = element.accessibilityPerformPress?() == true
        try #require(pressed, "\(summary) ignored a press", sourceLocation: sourceLocation)
    }

    var summary: String {
        let state = [value.map { "value \($0)" }, isEnabled ? nil : "disabled"].compactMap(\.self)
        return ([role?.rawValue ?? "no role", isSwitch ? "switch" : nil, "“\(name)”", "\(type(of: element))"] + state)
            .compactMap(\.self).joined(separator: " ")
    }
}
