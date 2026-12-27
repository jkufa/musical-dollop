import SwiftUI

struct Inspector: View {
    @Binding var lab: LabSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(lab.lesson.rawValue).font(.title3.bold())
                Spacer()
                Button("Reset lesson", systemImage: "arrow.counterclockwise") {
                    lab.resetLesson()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Reset this lesson")
            }
            .padding(.horizontal, 20)
            .frame(height: 54)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label {
                        Text(lab.discovery ?? lab.lesson.prompt)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: lab.discovery == nil ? "lightbulb" : "checkmark.circle.fill")
                            .accessibilityHidden(true).foregroundStyle(.tint)
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 36, alignment: .topLeading)
                    Divider()
                    switch lab.lesson {
                    case .layout: stacks
                    case .modifiers: modifiers
                    case .motion: motion
                    case .drawing: drawing
                    case .buttons: buttons
                    case .theme: theme
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(lab.lesson)
            Divider()
            Button {
                lab.lesson = lab.lesson.next
            } label: {
                HStack {
                    Text(lab.lesson == .theme ? "Back to Stacks" : "Next · \(lab.lesson.next.rawValue)")
                    Spacer()
                    Image(systemName: lab.lesson == .theme ? "arrow.uturn.backward" : "arrow.right")
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
                .padding(20)
            }
            .font(.headline)
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
        }
        .background(Color.paper)
    }

    @ViewBuilder private var stacks: some View {
        segments("Container", selection: $lab.layout.stack)
        field("Text alignment") {
            Picker("Text alignment", selection: $lab.layout.alignment) {
                ForEach(StackOptions.Alignment.allCases, id: \.self) { alignment in
                    Image(systemName: alignment.symbol)
                        .accessibilityLabel(alignment.rawValue.capitalized)
                        .tag(alignment)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
        if lab.layout.stack != .layered {
            Dial("Spacing", value: $lab.layout.spacing, range: 0...40)
        }
        Dial(
            lab.layout.stack == .horizontal ? "Cover width" : "Cover height",
            value: $lab.layout.coverSize, range: lab.layout.sizeRange, step: lab.layout.stack == .horizontal ? 4 : 5)
        Divider()
        Toggle("Show view bounds", isOn: $lab.layout.bounds)
            .toggleStyle(.switch)
            .controlSize(.small)
        if lab.layout.bounds {
            HStack(spacing: 16) {
                Label("Cover", systemImage: "square").foregroundStyle(.pink)
                Label("Details", systemImage: "square").foregroundStyle(.blue)
            }
            .font(.callout)
        }
    }

    @ViewBuilder private var modifiers: some View {
        field("Apply in order") {
            ForEach(lab.modifiers.order, id: \.self) { effect in
                HStack(spacing: 6) {
                    Toggle(".\(effect.rawValue)", isOn: $lab.modifiers.enabled[includes: effect])
                        .font(.system(.body, design: .monospaced))
                    Spacer()
                    moveButton(effect, isUp: true)
                    moveButton(effect, isUp: false)
                }
                .frame(height: 24)
            }
        }
        Divider()
        if lab.modifiers.enabled.contains(.padding) {
            Dial("Padding", value: $lab.modifiers.padding, range: 0...40)
        }
        if lab.modifiers.enabled.contains(.clipShape) {
            Dial("Corner radius", value: $lab.modifiers.corner, range: 0...90)
        }
        if lab.modifiers.enabled.contains(.shadow) {
            Dial("Shadow radius", value: $lab.modifiers.shadow, range: 0...30)
        }
    }

    private func moveButton(_ effect: ModifierOptions.Effect, isUp: Bool) -> some View {
        let name = "Move \(effect.rawValue) \(isUp ? "up" : "down")"
        return Button(name, systemImage: isUp ? "chevron.up" : "chevron.down") {
            lab.modifiers.move(effect, by: isUp ? -1 : 1)
        }
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .disabled(effect == (isUp ? lab.modifiers.order.first : lab.modifiers.order.last))
        .help(name)
    }

    @ViewBuilder private var motion: some View {
        field("Live state") {
            Toggle("Expanded", isOn: $lab.expanded)
            Toggle("Saved", isOn: $lab.saved[includes: .ridge])
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        Divider()
        segments("Animation", selection: $lab.motion.curve)
        if lab.motion.curve != .instant {
            Dial("Duration", value: $lab.motion.duration, range: 0.1...2, step: 0.1, unit: "s")
        }
        if lab.motion.curve == .spring {
            Dial("Bounce", value: $lab.motion.bounce, range: 0...0.6, step: 0.05, unit: "")
        }
        if reduceMotion {
            Text("Reduce Motion is on. Changes are instant.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var drawing: some View {
        Dial("Sun position · X", value: $lab.sky.sun.x, range: 0...1, step: 0.01, unit: "")
        Dial("Sun position · Y", value: $lab.sky.sun.y, range: 0...1, step: 0.01, unit: "")
        Dial("Sun radius", value: $lab.sky.radius, range: 0.03...0.3, step: 0.01, unit: "")
        Divider()
        Stepper("Mountain layers   \(lab.sky.layers)", value: $lab.sky.layers, in: 0...4)
        Toggle("Birds", isOn: $lab.sky.birds).toggleStyle(.switch).controlSize(.small)
    }

    @ViewBuilder private var buttons: some View {
        field("Save button") {
            Picker("Save button", selection: $lab.button.style) {
                Section("Native") {
                    ForEach(ButtonOptions.Style.allCases.filter { !$0.custom }, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                Section("Custom") {
                    ForEach(ButtonOptions.Style.allCases.filter(\.custom), id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
        }
        segments("Label", selection: $lab.button.content)
        if lab.button.style.custom {
            Dial("Pressed scale", value: $lab.button.scale, range: 0.6...1.15, step: 0.01, unit: "×")
                .disabled(reduceMotion)
            if reduceMotion { Text("Reduce Motion keeps the size fixed.").foregroundStyle(.secondary) }
        }
        Toggle("Disabled", isOn: $lab.button.disabled)
            .toggleStyle(.switch)
            .controlSize(.small)
    }

    @ViewBuilder private var theme: some View {
        field("Presets") {
            HStack {
                ForEach(ReadingTheme.Preset.allCases, id: \.self) { preset in
                    Button {
                        lab.theme = preset.theme
                    } label: {
                        Text(preset.rawValue)
                            .font(.system(.body, design: preset.theme.typeface.design))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .overlay {
                        if lab.theme == preset.theme {
                            RoundedRectangle(cornerRadius: 5).strokeBorder(.tint, lineWidth: 1.5)
                        }
                    }
                    .accessibilityAddTraits(lab.theme == preset.theme ? .isSelected : [])
                }
            }
        }
        field("Accent") {
            HStack {
                ForEach(ReadingTheme.Ink.allCases, id: \.self) { ink in
                    let selected = lab.theme.accent == ink
                    Button {
                        lab.theme.accent = ink
                    } label: {
                        Circle().fill(ink.color)
                            .frame(width: 26, height: 26)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").foregroundStyle(.white).fontWeight(.bold)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ink.rawValue.capitalized)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(ink.rawValue.capitalized)
                }
            }
        }
        Picker("Typeface", selection: $lab.theme.typeface) {
            ForEach(ReadingTheme.Typeface.allCases, id: \.self) { face in
                Text(face.rawValue.capitalized).fontDesign(face.design).tag(face)
            }
        }
        Dial("Corner radius", value: $lab.theme.corner, range: 0...34)
        Dial("Spacing", value: $lab.theme.space, range: 6...26)
        Divider()
        Toggle("Apply to first story only", isOn: $lab.localTheme)
            .toggleStyle(.switch)
            .controlSize(.small)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            content()
        }
    }

    private func segments<Value>(_ title: String, selection: Binding<Value>) -> some View
    where Value: CaseIterable & Hashable & RawRepresentable, Value.RawValue == String {
        field(title) {
            Picker(title, selection: selection) {
                ForEach(Array(Value.allCases), id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }
}

private struct Dial: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let step: CGFloat
    let unit: String

    init(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, step: CGFloat = 1, unit: String = " pt")
    {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.unit = unit
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(Double(value).formatted(.number.precision(.fractionLength(0...2))) + unit)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: { proposed in
                        value = range.lowerBound + ((proposed - range.lowerBound) / step).rounded() * step
                    }), in: range
            ) { Text(title) }
            .labelsHidden()
            .controlSize(.small)
        }
    }
}
