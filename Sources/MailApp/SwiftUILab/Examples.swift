import SwiftUI

extension CGFloat {
    var literal: String {
        Double(self).formatted(.number.locale(Locale(identifier: "en_US_POSIX")).precision(.fractionLength(0...2)))
    }
}

extension LabSession {
    func example(reduceMotion: Bool) -> String {
        switch lesson {
        case .layout: layout.example
        case .modifiers: modifiers.example
        case .motion:
            """
            @State private var expanded = false
            @State private var saved = false

            VStack {
                if expanded { Text(story.excerpt) }
                Button(expanded ? "Close" : "Read") { expanded.toggle() }
                SaveButton(saved: $saved)
            }
            .animation(\(motion.source(reduceMotion: reduceMotion)), value: expanded)
            """
        case .drawing: sky.example
        case .buttons: button.example
        case .theme:
            """
            let palette = ReadingTheme(
                accent: \(theme.accent.source),
                typeface: \(theme.typeface.source), corner: \(theme.corner.literal), space: \(theme.space.literal)
            )

            \(localTheme ? "ShelfRow(story: .ridge)" : "ReadingShelf()")
                .environment(\\.readingTheme, palette)

            @Environment(\\.readingTheme) private var theme
            """
        }
    }
}

extension ReadingTheme.Ink {
    var source: String {
        let resolved = color.resolve(in: EnvironmentValues())
        let red = CGFloat(resolved.red).literal
        let green = CGFloat(resolved.green).literal
        let blue = CGFloat(resolved.blue).literal
        return "Color(red: \(red), green: \(green), blue: \(blue))"
    }
}

extension LabSession {
    var themeSource: String {
        """
        import SwiftUI

        struct ReadingTheme {
            var accent: Color = \(theme.accent.source)
            var typeface: Font.Design = \(theme.typeface.source)
            var corner: CGFloat = \(theme.corner.literal)
            var space: CGFloat = \(theme.space.literal)
        }

        extension EnvironmentValues {
            @Entry var readingTheme = ReadingTheme()
        }

        \(shelfButton.styleExample)

        struct ReadingExample: View {
            @State private var saved = false

            var body: some View {
                Button(saved ? "Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark") {
                    saved.toggle()
                }
                .buttonStyle(ReadingButton())
                .environment(\\.readingTheme, ReadingTheme())
            }
        }
        """
    }
}

extension StackOptions {
    fileprivate var example: String {
        let text = "Details(alignment: .\(alignment.rawValue))"
        let coverView = "Landscape().frame(height: \(coverSize.literal))"
        switch stack {
        case .vertical:
            return """
                VStack(alignment: .\(alignment.rawValue), spacing: \(spacing.literal)) {
                    \(coverView)
                    \(text)
                }
                """
        case .horizontal:
            return """
                HStack(spacing: \(spacing.literal)) {
                    Landscape().frame(width: \(coverSize.literal), height: 208)
                    \(text)
                }
                """
        case .layered:
            return """
                ZStack(alignment: .bottom) {
                    Landscape().frame(height: \(coverSize.literal))
                    \(text)
                        .padding()
                        .background(.regularMaterial)
                        .padding()
                }
                """
        }
    }
}

extension ModifierOptions {
    fileprivate var example: String {
        let effects = order.filter(enabled.contains).map { effect in
            switch effect {
            case .padding: ".padding(\(padding.literal))"
            case .background: ".background(Color.paper)"
            case .clipShape: ".clipShape(.rect(cornerRadius: \(corner.literal)))"
            case .shadow: ".shadow(color: .black.opacity(0.22), radius: \(shadow.literal), y: 5)"
            }
        }
        return (["StoryCard()"] + effects).joined(separator: "\n    ")
    }
}

extension MotionOptions {
    fileprivate func source(reduceMotion: Bool) -> String {
        guard !reduceMotion else { return "nil" }
        switch curve {
        case .instant: return "nil"
        case .ease: return ".easeInOut(duration: \(duration.literal))"
        case .spring: return ".spring(duration: \(duration.literal), bounce: \(bounce.literal))"
        }
    }
}

extension Sky {
    fileprivate var example: String {
        """
        Canvas { context, size in
            let x = size.width * \(sun.x.literal)
            let y = size.height * \(sun.y.literal)
            let radius = min(size.width, size.height) * \(radius.literal)
            drawSky(in: &context)
            drawSun(x: x, y: y, radius: radius, in: &context)
            \(birds ? "drawBirds(in: &context)\n    " : "")drawRidges(count: \(layers), in: &context)
        }
        """
    }
}

extension ButtonOptions {
    fileprivate var example: String {
        let label: String =
            switch content {
            case .both: "titleAndIcon"
            case .icon: "iconOnly"
            case .text: "titleOnly"
            }
        let buttonStyle: String =
            switch style {
            case .automatic: ".automatic"
            case .prominent: ".borderedProminent"
            case .plain: ".plain"
            case .filled, .outline: "ReadingButton(outline: \(style == .outline), scale: \(scale.literal))"
            }
        return """
            Button { saved.toggle() } label: {
                Label(saved ? "Saved" : "Save",
                      systemImage: saved ? "bookmark.fill" : "bookmark")
                    .labelStyle(.\(label))
            }
            .buttonStyle(\(buttonStyle))
            .disabled(\(disabled))
            """
    }

    var styleExample: String {
        """
        struct ReadingButton: ButtonStyle {
            var outline = \(style == .outline)
            var scale: CGFloat = \(scale.literal)
            @Environment(\\.readingTheme) private var theme
            @Environment(\\.isEnabled) private var enabled
            @Environment(\\.colorScheme) private var scheme
            @Environment(\\.accessibilityReduceMotion) private var reduceMotion

            func makeBody(configuration: Configuration) -> some View {
                let shape = RoundedRectangle(cornerRadius: theme.corner * 0.65)
                let ink = theme.accent
                let line = scheme == .dark ? ink.mix(with: .white, by: 0.47) : ink
                configuration.label
                    .font(.system(.body, design: theme.typeface, weight: .semibold))
                    .padding(.horizontal, theme.space)
                    .padding(.vertical, theme.space / 2 + 2)
                    .foregroundStyle(outline ? line : .white)
                    .background(outline ? .clear : ink, in: shape)
                    .overlay { if outline { shape.strokeBorder(line, lineWidth: 1.5) } }
                    .contentShape(shape)
                    .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.4)
                    .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            }
        }
        """
    }
}
