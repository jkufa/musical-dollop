import SwiftUI

struct StoryPreview: View {
    @Binding var lab: LabSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if lab.lesson == .theme {
                shelf
            } else if lab.lesson == .drawing {
                SkyStudio(sky: $lab.sky)
            } else {
                StoryCard(lab: $lab)
            }
        }
        .environment(\.readingTheme, lab.lesson == .theme && lab.localTheme ? ReadingTheme() : lab.theme)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: lab.theme)
        .animation(lab.motion.animation(reduceMotion: reduceMotion), value: lab.expanded)
    }

    private var shelf: some View {
        VStack(spacing: 12) {
            ForEach(Story.allCases, id: \.self) { story in
                ShelfRow(story: story, sky: lab.sky, button: lab.shelfButton, saved: $lab.saved[includes: story])
                    .transformEnvironment(\.readingTheme) { inherited in
                        if lab.localTheme && story == .ridge { inherited = lab.theme }
                    }
            }
        }
        .frame(maxWidth: 520)
    }
}

private struct ShelfRow: View {
    let story: Story
    let sky: Sky
    let button: ButtonOptions
    @Binding var saved: Bool
    @Environment(\.readingTheme) private var theme

    var body: some View {
        HStack(spacing: theme.space) {
            Landscape(story: story, sky: sky)
                .frame(width: 86, height: 76)
                .clipShape(.rect(cornerRadius: theme.corner * 0.65))
            VStack(alignment: .leading, spacing: theme.space / 3) {
                Text(story.rawValue)
                    .font(.system(.title2, design: theme.typeface.design, weight: .bold))
                Text("\(story.minutes) min read")
                    .font(.system(.body, design: theme.typeface.design))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            SaveButton(saved: $saved, options: button)
                .accessibilityLabel(saved ? "Remove \(story.rawValue) from saved" : "Save \(story.rawValue)")
        }
        .padding(theme.space)
        .background {
            RoundedRectangle(cornerRadius: theme.corner).fill(Color.paper)
                .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
        }
    }
}

private struct StoryCard: View {
    @Binding var lab: LabSession
    @Environment(\.readingTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var layout: StackOptions {
        lab.lesson == .layout ? lab.layout : StackOptions(spacing: theme.space)
    }

    var body: some View {
        Group {
            if lab.lesson == .modifiers {
                contents.modifier(CardEffects(options: lab.modifiers))
            } else {
                contents
                    .padding(layout.stack == .layered ? 0 : theme.space)
                    .background {
                        RoundedRectangle(cornerRadius: theme.corner).fill(Color.paper)
                            .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
                    }
            }
        }
        .frame(maxWidth: layout.stack == .horizontal ? 570 : 426)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: layout.stack)
    }

    @ViewBuilder private var contents: some View {
        switch layout.stack {
        case .vertical:
            VStack(alignment: layout.alignment.horizontal, spacing: layout.spacing) {
                cover.frame(height: layout.coverSize)
                details
            }
        case .horizontal:
            HStack(spacing: layout.spacing) {
                cover.frame(width: layout.coverSize, height: 208)
                details
            }
        case .layered:
            ZStack(alignment: .bottom) {
                cover.frame(height: layout.coverSize)
                details
                    .padding(theme.space)
                    .background(.regularMaterial, in: .rect(cornerRadius: theme.corner * 0.75))
                    .padding(theme.space)
            }
        }
    }

    private var cover: some View {
        Landscape(story: .ridge, sky: lab.sky)
            .clipShape(.rect(cornerRadius: layout.stack == .layered ? theme.corner : theme.corner * 0.65))
            .overlay { if layout.bounds { Rectangle().strokeBorder(.pink, lineWidth: 2) } }
    }

    private var details: some View {
        VStack(alignment: layout.alignment.horizontal, spacing: 8) {
            HStack(spacing: 6) {
                Text("FIELD NOTES").tracking(1.3).fontWeight(.bold)
                Text("·  6 MIN READ").tracking(0.6)
            }
            .font(.system(.caption, design: theme.typeface.design))
            .foregroundStyle(.secondary)
            Text(Story.ridge.rawValue)
                .font(theme.headline)
                .multilineTextAlignment(textAlignment)
            if lab.expanded {
                Text(Story.ridge.excerpt)
                    .font(.system(.body, design: theme.typeface.design))
                    .lineSpacing(3)
                    .multilineTextAlignment(textAlignment)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .offset(y: -5)))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: theme.space) { actions }.fixedSize()
                VStack(alignment: layout.alignment.horizontal, spacing: 10) { actions }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: layout.alignment.horizontal, vertical: .center))
        .overlay { if layout.bounds { Rectangle().strokeBorder(.blue, lineWidth: 2) } }
    }

    @ViewBuilder private var actions: some View {
        SaveButton(
            saved: $lab.saved[includes: .ridge], options: lab.lesson == .buttons ? lab.button : ButtonOptions())
        Button {
            lab.expanded.toggle()
        } label: {
            HStack(spacing: 5) {
                Text(lab.expanded ? "Close" : "Read")
                Image(systemName: "chevron.down")
                    .accessibilityHidden(true)
                    .imageScale(.small)
                    .rotationEffect(.degrees(lab.expanded ? 180 : 0))
            }
            .font(.system(.body, design: theme.typeface.design, weight: .semibold))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var textAlignment: TextAlignment {
        switch layout.alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

private struct CardEffects: ViewModifier {
    let options: ModifierOptions

    func body(content: Content) -> some View {
        options.order.filter(options.enabled.contains).reduce(AnyView(content)) { view, effect in
            switch effect {
            case .padding: AnyView(view.padding(options.padding))
            case .background: AnyView(view.background(Color.paper))
            case .clipShape: AnyView(view.clipShape(.rect(cornerRadius: options.corner)))
            case .shadow: AnyView(view.shadow(color: .black.opacity(0.22), radius: options.shadow, y: 5))
            }
        }
    }
}

private struct SaveButton: View {
    @Binding var saved: Bool
    let options: ButtonOptions
    @Environment(\.readingTheme) private var theme

    var body: some View {
        Group {
            switch options.style {
            case .automatic: button.buttonStyle(.automatic)
            case .prominent: button.buttonStyle(.borderedProminent).tint(theme.accent.color)
            case .plain: button.buttonStyle(.plain)
            case .filled, .outline:
                button.buttonStyle(ReadingButton(outline: options.style == .outline, scale: options.scale))
            }
        }
        .disabled(options.disabled)
        .help(saved ? "Remove from saved" : "Save story")
    }

    private var button: some View {
        Button {
            saved.toggle()
        } label: {
            let label = Label(saved ? "Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark")
            switch options.content {
            case .both: label.labelStyle(.titleAndIcon)
            case .text: label.labelStyle(.titleOnly)
            case .icon: label.labelStyle(.iconOnly)
            }
        }
    }
}

struct ReadingButton: ButtonStyle {
    var outline = false
    var scale = 0.93
    @Environment(\.readingTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.corner * 0.65)
        let ink = theme.accent.color
        let line = scheme == .dark ? ink.mix(with: .white, by: 0.47) : ink
        configuration.label
            .font(.system(.body, design: theme.typeface.design, weight: .semibold))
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

private struct SkyStudio: View {
    @Binding var sky: Sky
    var body: some View {
        GeometryReader { proxy in
            Landscape(story: .ridge, sky: sky)
                .clipShape(.rect(cornerRadius: 16))
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in sky.place(at: drag.location, in: proxy.size) }
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Center the sun")
                .accessibilityAction { sky.sun = .center }
        }
        .aspectRatio(1.6, contentMode: .fit)
        .frame(maxWidth: 610)
        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }
}
