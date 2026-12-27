import MailApp
import SwiftUI

struct ColorPage: View {
    @Binding var state: PlaygroundState
    @Environment(\.colorSchemeContrast) private var systemContrast

    var body: some View {
        Text(
            "Each value is resolved in its own pane. A system style follows its surroundings, so it has no fixed value."
        )
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        if let palette = state.palette.palette {
            Specimen(
                title: "Seed", detail: SeedChange.summary(of: palette, contrast: state.contrast(in: systemContrast)),
                increasedContrast: state.increasedContrast
            ) {
                SeedSwatches(palette: palette)
            }
        }
        ForEach(state.catalog.colors) { role in
            Specimen(title: role.name, detail: role.usage, increasedContrast: state.increasedContrast) {
                RoleSwatches(role: role)
            }
        }
        let categories = state.catalog.categories
        Specimen(title: categories.name, detail: categories.usage, increasedContrast: state.increasedContrast) {
            CategorySwatches(role: categories)
        }
    }
}

struct SeedChange: Identifiable {
    let name: String
    let color: PaletteColor
    let seed: SRGB

    var id: String { name }
    var isAdjusted: Bool { color != PaletteColor(seed) }

    static func all(in palette: SeedPalette, variant: PaletteVariant) -> [Self] {
        [("Links & tint", PaletteToken.action), ("Outlines & dots", .cue)].map { name, token in
            Self(name: name, color: palette.table[token, variant], seed: palette.seed)
        }
    }

    static func summary(of palette: SeedPalette, contrast: ColorSchemeContrast) -> String {
        let changes = [ColorScheme.light, .dark].flatMap { all(in: palette, variant: PaletteVariant($0, contrast)) }
        return changes.contains(where: \.isAdjusted)
            ? "\(palette.seed.hex) is made lighter or darker where it needs more contrast."
            : "\(palette.seed.hex) has enough contrast to use as it is."
    }
}

private struct SeedSwatches: View {
    let palette: SeedPalette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            swatch("Seed", palette.seed, note: "Your color")
            ForEach(SeedChange.all(in: palette, variant: PaletteVariant(scheme, contrast))) { change in
                swatch(change.name, change.color.base, note: change.isAdjusted ? "Adjusted" : "Same as seed")
            }
        }
        .padding(14)
    }

    private func swatch(_ name: String, _ color: SRGB, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            RoundedRectangle(cornerRadius: 6).fill(color.swatch).strokeBorder(.separator)
                .frame(height: 28).padding(.bottom, 4).accessibilityHidden(true)
            Text(name)
            Text(color.hex).monospacedDigit().textSelection(.enabled)
            Text(note).paneSecondary()
        }
        .font(.callout)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

enum ColorValue: Equatable {
    case system, transparent
    case resolved(hex: String, percent: Int)

    init(_ color: Color.Resolved?) {
        guard let color else {
            self = .system
            return
        }
        let percent = Int((color.opacity * 100).rounded())
        self =
            percent == 0
            ? .transparent
            : .resolved(hex: "#" + [color.red, color.green, color.blue].map(Self.hex).joined(), percent: percent)
    }

    var text: String {
        switch self {
        case .system: "System style"
        case .transparent: "None"
        case .resolved(let hex, let percent): percent == 100 ? hex : "\(hex) \(percent)%"
        }
    }

    private static func hex(_ component: Float) -> String {
        let digits = String(Int((min(max(component, 0), 1) * 255).rounded()), radix: 16, uppercase: true)
        return digits.count == 1 ? "0" + digits : digits
    }
}

extension DesignColor {
    func value(in environment: EnvironmentValues) -> ColorValue {
        ColorValue(color(environment)?.resolve(in: environment))
    }
}

private struct RoleSwatches: View {
    let role: DesignColorRole

    var body: some View {
        HStack(spacing: 16) {
            RoleSample(role: role).frame(width: 128, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(role.colors) { ColorPart(part: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
    }
}

private struct RoleSample: View {
    let role: DesignColorRole

    var body: some View {
        if role.name == "problemSymbol" {
            DesignProblem("Can’t connect").padding(.leading, 10)
        } else if let only = role.colors.first, role.colors.count == 1, only.kind != .fill {
            Group {
                if only.kind == .outline {
                    Rectangle().fill(only.style).frame(height: 1).accessibilityHidden(true)
                } else {
                    Text("Sample text").foregroundStyle(only.style)
                }
            }
            .padding(10)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let mark = style(.mark) { Circle().fill(mark).frame(width: 7, height: 7) }
                    Text("Primary text")
                }
                if let detail = style(.text) { Text("Detail text").font(.callout).foregroundStyle(detail) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if let fill = style(.fill), let outline = style(.outline) {
                    RoundedRectangle(cornerRadius: 8).fill(fill).strokeBorder(outline)
                }
            }
        }
    }

    private func style(_ kind: DesignColor.Kind) -> AnyShapeStyle? {
        role.colors.first { $0.kind == kind }?.style
    }
}

private struct ColorPart: View {
    let part: DesignColor
    @Environment(\.self) private var environment

    var body: some View {
        let value = part.value(in: environment)
        HStack(spacing: 8) {
            swatch(value).frame(width: 20, height: 16).accessibilityHidden(true)
            Text(part.name)
            Spacer(minLength: 0)
            Text(value.text).monospacedDigit().paneSecondary().textSelection(.enabled)
        }
        .font(.callout)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func swatch(_ value: ColorValue) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        if value == .transparent {
            shape.strokeBorder(.tertiary, style: StrokeStyle(dash: [2, 2]))
        } else {
            switch part.kind {
            case .fill: shape.fill(part.style).strokeBorder(.separator)
            case .outline: shape.strokeBorder(part.style, lineWidth: 2)
            case .text: Text("Aa").foregroundStyle(part.style)
            case .mark: Circle().fill(part.style).frame(width: 9, height: 9)
            }
        }
    }
}

private struct CategorySwatches: View {
    let role: DesignColorRole
    @Environment(\.self) private var environment

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 12) {
            ForEach(role.colors) { part in
                VStack(alignment: .leading, spacing: 1) {
                    Text(part.name).foregroundStyle(part.style)
                    Text(part.value(in: environment).text)
                        .font(.caption).monospacedDigit().paneSecondary().textSelection(.enabled)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
    }
}
