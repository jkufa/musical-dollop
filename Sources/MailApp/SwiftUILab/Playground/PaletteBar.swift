import MailApp
import SwiftUI

struct PaletteBar: View {
    static let height: CGFloat = 44

    @Binding var state: PlaygroundState
    @Environment(\.colorSchemeContrast) private var systemContrast
    @FocusState private var editing: Bool

    private var palette: PaletteEditor { state.palette }

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                ColorPicker("Seed color", selection: pickedColor, supportsOpacity: false)
                    .labelsHidden()
                    .help(palette.seed == nil ? "Pick a seed color" : "Change the seed color")
                hexField
                presets
            }
            .overlay(alignment: .topLeading) {
                if let problem = palette.problem { HexProblem(message: problem.message).offset(y: 32) }
            }
            neutrals
            Spacer(minLength: 0)
            summary
            Button("Use system colors") { state.palette.useSystemColors() }
                .buttonStyle(.borderless)
                .disabled(palette.seed == nil)
                .help(palette.seed == nil ? "The examples already use system colors." : "Clear the seed color")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, PlaygroundLayout.pageInset)
        .frame(height: Self.height)
        .background(Color.paper)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Palette")
    }

    private var pickedColor: Binding<Color> {
        Binding {
            palette.shownColor.swatch
        } set: { color in
            state.palette.pick(SRGB(gamutMapping: color.resolve(in: EnvironmentValues())))
        }
    }

    private var draft: Binding<String> {
        Binding(get: { palette.draft }, set: { state.palette.edit($0) })
    }

    private var tintsNeutrals: Binding<Bool> {
        Binding(get: { palette.neutrals == .tinted }, set: { state.palette.setNeutrals($0 ? .tinted : .native) })
    }

    private var hexField: some View {
        TextField("Seed hex", text: draft, prompt: Text("#808D76"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .frame(width: 100)
            .focused($editing)
            .onSubmit(commit)
            .onChange(of: editing) { if !editing { commit() } }
            .help("Type a hex color, then press Return")
            .accessibilityHint(palette.problem?.message ?? "")
    }

    private var presets: some View {
        Menu("Presets") {
            presetSection("Colors", SeedPreset.favorites)
            presetSection("Edge cases", SeedPreset.extremes)
        }
        .fixedSize()
        .help("Choose a seed color")
    }

    private func presetSection(_ title: String, _ presets: [SeedPreset]) -> some View {
        Section(title) {
            ForEach(presets) { preset in
                Toggle(
                    isOn: Binding {
                        palette.seed == preset.color
                    } set: { _ in
                        state.palette.choose(preset.color)
                    }
                ) {
                    Label {
                        Text(preset.name)
                    } icon: {
                        preset.icon
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        }
    }

    private var neutrals: some View {
        Toggle("Tinted neutrals", isOn: tintsNeutrals)
            .toggleStyle(.checkbox)
            .disabled(palette.seed == nil)
            .help(
                palette.seed == nil
                    ? "Choose a seed color to tint backgrounds, text and dividers."
                    : "Gives backgrounds, text and dividers a hint of the seed. Turn off for native macOS neutrals."
            )
    }

    private var summary: some View {
        let count = state.failures(in: systemContrast).count
        return Button {
            state.page = .contrast
        } label: {
            Label(ContrastSummary.text(failures: count), systemImage: ContrastSummary.symbol(failures: count))
                .monospacedDigit()
        }
        .buttonStyle(.borderless)
        .help("Open the Contrast page")
        .accessibilityLabel("Contrast: \(ContrastSummary.text(failures: count))")
    }

    private func commit() {
        state.palette.commit()
        if let problem = state.palette.problem {
            AccessibilityNotification.Announcement(problem.message).post()
        }
    }
}

enum ContrastSummary {
    static func text(failures: Int) -> String { failures == 0 ? "Required checks pass" : "\(failures) below target" }
    static func text(failures: Int, of count: Int) -> String {
        failures == 0 ? "All \(count) required checks pass" : "\(failures) of \(count) required checks below target"
    }
    static func advisoryText(_ results: [ContrastResult]) -> String {
        let advisory = results.filter { $0.pair.advisory != nil }
        let below = advisory.count { $0.level == .fails }
        return "\(below) of \(advisory.count) advisory checks below target"
    }
    static func symbol(failures: Int) -> String { failures == 0 ? "checkmark.circle" : "exclamationmark.triangle" }
}

private struct HexProblem: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.paper, in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
            .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
            .fixedSize()
            .allowsHitTesting(false)
    }
}

extension SeedPreset {
    fileprivate var icon: Image {
        Image(
            nsImage: NSImage(size: NSSize(width: 14, height: 14), flipped: false) { bounds in
                let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
                NSColor(color.swatch).setFill()
                circle.fill()
                NSColor.separatorColor.setStroke()
                circle.stroke()
                return true
            })
    }
}
