import SwiftUI

enum Lesson: String, CaseIterable {
    case layout = "Stacks"
    case modifiers = "Modifiers"
    case motion = "State & motion"
    case drawing = "Drawing"
    case buttons = "Button styles"
    case theme = "Shared theme"

    var symbol: String {
        switch self {
        case .layout: "square.stack.3d.up"
        case .modifiers: "slider.horizontal.3"
        case .motion: "waveform.path"
        case .drawing: "scribble.variable"
        case .buttons: "button.horizontal"
        case .theme: "paintpalette"
        }
    }

    var prompt: String {
        switch self {
        case .layout: "Switch to ZStack to put the title over the cover."
        case .modifiers: "Move background above padding. Watch the edges."
        case .motion: "Click Read on the card. Watch the switch follow."
        case .drawing: "Drag the sun across the sky. Move it below the peaks."
        case .buttons: "Try a native style, then press and hold a custom button."
        case .theme: "Pick Mono. Watch all three stories change together."
        }
    }

    var next: Lesson {
        Self.allCases.drop(while: { $0 != self }).dropFirst().first ?? .layout
    }
}

struct Sky: Equatable {
    var sun = UnitPoint(x: 0.65, y: 0.34)
    var radius: CGFloat = 0.13
    var layers = 4
    var birds = true

    mutating func place(at point: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        sun = UnitPoint(x: min(1, max(0, point.x / size.width)), y: min(1, max(0, point.y / size.height)))
    }
}

enum Story: String, CaseIterable {
    case ridge = "Above the treeline"
    case dusk = "The last light"
    case forest = "Into the pines"

    var excerpt: String {
        switch self {
        case .ridge: "We left before dawn. By the time we reached the ridge, the valley had filled with clouds."
        case .dusk: "Just before sunset, every peak turned pink. The color traveled slowly down the mountainside."
        case .forest: "The trail dipped into the trees. Somewhere below us, a stream was stirring the quiet."
        }
    }

    var minutes: Int {
        switch self {
        case .ridge: 6
        case .dusk: 4
        case .forest: 8
        }
    }
}

struct StackOptions: Equatable {
    enum Stack: String, CaseIterable {
        case vertical = "VStack"
        case horizontal = "HStack"
        case layered = "ZStack"
    }

    enum Alignment: String, CaseIterable {
        case leading, center, trailing

        var horizontal: HorizontalAlignment {
            switch self {
            case .leading: .leading
            case .center: .center
            case .trailing: .trailing
            }
        }
        var symbol: String {
            switch self {
            case .leading: "text.alignleft"
            case .center: "text.aligncenter"
            case .trailing: "text.alignright"
            }
        }
    }

    var stack: Stack = .vertical
    var alignment: Alignment = .leading
    var spacing: CGFloat = 16
    var cover: CGFloat = 180
    var bounds = false

    var coverSize: CGFloat {
        get {
            switch stack {
            case .vertical: cover
            case .horizontal: cover * 0.8
            case .layered: cover + 134
            }
        }
        set {
            switch stack {
            case .vertical: cover = newValue
            case .horizontal: cover = newValue / 0.8
            case .layered: cover = newValue - 134
            }
        }
    }

    var sizeRange: ClosedRange<CGFloat> {
        switch stack {
        case .vertical: 90...240
        case .horizontal: 72...192
        case .layered: 224...374
        }
    }
}

struct ModifierOptions: Equatable {
    enum Effect: String, CaseIterable {
        case padding, background, clipShape, shadow
    }

    var order = Effect.allCases
    var enabled = Set(Effect.allCases)
    var padding: CGFloat = 22
    var corner: CGFloat = 24
    var shadow: CGFloat = 12

    mutating func move(_ effect: Effect, by offset: Int) {
        guard let index = order.firstIndex(of: effect), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
    }
}

struct MotionOptions: Equatable {
    enum Curve: String, CaseIterable {
        case instant = "None"
        case ease = "Ease"
        case spring = "Spring"
    }

    var curve: Curve = .spring
    var duration: CGFloat = 0.5
    var bounce: CGFloat = 0.25

    func animation(reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        switch curve {
        case .instant: return nil
        case .ease: return .easeInOut(duration: duration)
        case .spring: return .spring(duration: duration, bounce: bounce)
        }
    }
}

struct ButtonOptions: Equatable {
    enum Style: String, CaseIterable {
        case automatic = "Automatic"
        case prominent = "Prominent"
        case plain = "Plain"
        case filled = "Filled"
        case outline = "Outline"

        var custom: Bool { self == .filled || self == .outline }
    }

    enum Content: String, CaseIterable {
        case both = "Both"
        case text = "Text"
        case icon = "Icon"
    }

    var style: Style = .filled
    var content: Content = .both
    var scale: CGFloat = 0.93
    var disabled = false
}

struct LabSession {
    var lesson: Lesson = .layout
    var layout = StackOptions()
    var modifiers = ModifierOptions()
    var motion = MotionOptions()
    var sky = Sky()
    var button = ButtonOptions()
    var theme = ReadingTheme()
    var localTheme = false
    var saved = Set<Story>()
    var expanded = false

    var shelfButton: ButtonOptions {
        ButtonOptions(style: button.style.custom ? button.style : .filled, content: .icon, scale: button.scale)
    }

    var discovery: String? {
        switch lesson {
        case .layout:
            return switch layout.stack {
            case .vertical: layout.bounds ? "The stack puts space between the two outlines." : nil
            case .horizontal: "HStack puts the same two views side by side."
            case .layered: "ZStack draws the last view on top."
            }
        case .modifiers:
            if !modifiers.enabled.contains(.background) { return "The dots show through without a background." }
            if let first = modifiers.order.first(where: { $0 == .background || $0 == .padding }),
                first == .background, modifiers.enabled.contains(.padding)
            {
                return "The padding now sits outside the background."
            }
            return nil
        case .motion:
            return expanded ? "Both controls change the same state. Try the switch." : nil
        case .drawing:
            return sky.layers == 0 ? "Canvas draws the sky first. Add the ridges back one at a time." : nil
        case .buttons:
            return button.disabled ? "Disabled buttons ignore presses in every style." : nil
        case .theme:
            if localTheme { return "Only the first row inherits your theme. Try a new accent." }
            return theme != ReadingTheme() ? "One theme styles every row. Try limiting it to the first." : nil
        }
    }

    mutating func resetLesson() {
        switch lesson {
        case .layout: layout = StackOptions()
        case .modifiers: modifiers = ModifierOptions()
        case .motion:
            motion = MotionOptions()
            expanded = false
        case .drawing: sky = Sky()
        case .buttons: button = ButtonOptions()
        case .theme:
            theme = ReadingTheme()
            localTheme = false
        }
    }
}

extension Set {
    subscript(includes element: Element) -> Bool {
        get { contains(element) }
        set {
            if newValue { insert(element) } else { remove(element) }
        }
    }
}
