import MailApp
import SwiftUI

struct ContrastRow: Identifiable {
    let pair: ContrastPair
    let light: ContrastResult
    let dark: ContrastResult

    var id: String { pair.id }
    var needsAttention: Bool { light.needsAttention || dark.needsAttention }

    func notes(hasSeed: Bool) -> [String] {
        [
            light.isSystem && dark.isSystem && (hasSeed || needsAttention) ? "System color" : nil,
            light.isEstimate || dark.isEstimate ? "Estimated contrast" : nil,
            pair.advisory.map { "Advisory. \($0)" },
        ].compactMap(\.self)
    }
}

struct ContrastGroup: Identifiable {
    let section: ContrastPair.Section
    let rows: [ContrastRow]

    var id: String { section.rawValue }

    static func all(
        in report: ContrastReport, contrast: ColorSchemeContrast, filter: ContrastFilter
    ) -> [Self] {
        let dark = Dictionary(
            uniqueKeysWithValues: report.results(PaletteVariant(.dark, contrast)).map { ($0.pair.id, $0) })
        let rows = report.results(PaletteVariant(.light, contrast)).compactMap { light in
            dark[light.pair.id].map { ContrastRow(pair: light.pair, light: light, dark: $0) }
        }
        return ContrastPair.Section.allCases.map { section in
            let own = rows.filter { $0.pair.section == section }
            let failing = own.filter(\.needsAttention)
            return Self(
                section: section, rows: filter == .attention ? failing : failing + own.filter { !$0.needsAttention })
        }
        .filter { !$0.rows.isEmpty }
    }
}

extension ContrastResult {
    var needsAttention: Bool { level == .fails && pair.advisory == nil }

    var levelText: String {
        switch level {
        case .fails: "Below \(pair.use.minimum.formatted())"
        case .passes: "Pass"
        case .doubleA: "AA"
        case .tripleA: "AAA"
        }
    }

    var levelSymbol: String {
        guard level == .fails else { return "checkmark" }
        return pair.advisory == nil ? "exclamationmark.triangle" : "info.circle"
    }
}

enum ContrastColumns {
    static let sample: CGFloat = 196
    static let action: CGFloat = 24
    static let spacing: CGFloat = 16
}

struct ContrastHeadings: View {
    var body: some View {
        HStack(spacing: ContrastColumns.spacing) {
            Text("Pair").frame(maxWidth: .infinity, alignment: .leading)
            Label("Light", systemImage: "sun.max").frame(width: ContrastColumns.sample, alignment: .leading)
            Label("Dark", systemImage: "moon").frame(width: ContrastColumns.sample, alignment: .leading)
            Color.clear.frame(width: ContrastColumns.action, height: 0)
        }
    }
}

struct ContrastPage: View {
    @Binding var state: PlaygroundState
    @Environment(\.colorSchemeContrast) private var systemContrast

    var body: some View {
        let contrast = state.contrast(in: systemContrast)
        let failures = state.failures(in: systemContrast)
        let results = state.palette.report.results.filter { $0.variant.contrast == contrast }
        let required = results.count { $0.pair.advisory == nil }
        let groups = ContrastGroup.all(in: state.palette.report, contrast: contrast, filter: state.contrastFilter)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Label(
                    ContrastSummary.text(failures: failures.count, of: required),
                    systemImage: ContrastSummary.symbol(failures: failures.count)
                )
                .font(.headline)
                Spacer(minLength: 0)
                Picker("Show", selection: $state.contrastFilter) {
                    ForEach(ContrastFilter.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            Text(ContrastSummary.advisoryText(results))
                .foregroundStyle(.secondary)
            Text(
                "Ratios are calculated from palette values. Materials are estimates and increased contrast is "
                    + "simulated. Tests measure rendered pixels separately."
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if failures.contains(where: \.isSystem) { SystemHint(hasSeed: state.palette.seed != nil) }
        }
        if groups.isEmpty {
            ContentUnavailableView(
                "Nothing needs attention", systemImage: "checkmark.circle",
                description: Text("Every required pair meets its target in light and dark.")
            )
            .frame(maxWidth: .infinity, minHeight: 240)
        }
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 0) {
                Text(group.section.rawValue).font(.headline).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                ForEach(group.rows) { row in
                    Divider()
                    ContrastLine(row: row, hasSeed: state.palette.seed != nil) { state.open(row.pair) }
                }
            }
        }
    }
}

private struct SystemHint: View {
    let hasSeed: Bool

    var body: some View {
        Label(
            hasSeed
                ? "Some macOS colors are below target. Tinted neutrals replaces the text and divider colors."
                : "Some macOS colors are below target. Choose a seed color, then Tinted neutrals, to replace them.",
            systemImage: "info.circle"
        )
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ContrastLine: View {
    let row: ContrastRow
    let hasSeed: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: ContrastColumns.spacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.pair.title)
                let notes = row.notes(hasSeed: hasSeed)
                if !notes.isEmpty {
                    Text(notes.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            ContrastMeasurement(result: row.light, appearance: "Light")
            ContrastMeasurement(result: row.dark, appearance: "Dark")
            Button("Show \(row.pair.title) in \(row.pair.example.page.rawValue)", systemImage: "arrow.right.circle") {
                open()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Show in \(row.pair.example.page.rawValue)")
            .frame(width: ContrastColumns.action)
        }
        .padding(.vertical, 7)
    }
}

private struct ContrastMeasurement: View {
    let result: ContrastResult
    let appearance: String

    var body: some View {
        HStack(spacing: 8) {
            ContrastSample(result: result)
            Text(result.ratioText).monospacedDigit().frame(width: 54, alignment: .trailing)
            Label(result.levelText, systemImage: result.levelSymbol)
                .labelStyle(CompactLabel())
                .foregroundStyle(result.needsAttention ? .primary : .secondary)
                .fontWeight(result.needsAttention ? .medium : .regular)
        }
        .lineLimit(1)
        .frame(width: ContrastColumns.sample, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(appearance): \(result.ratioText), \(result.levelText)")
    }
}

private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.frame(width: 16)
            configuration.title
        }
    }
}

enum ContrastMark {
    case text, outline, dot, symbol, fill, line

    init(_ pair: ContrastPair) {
        self =
            switch pair.foreground {
            case .problem: .symbol
            case .navigationFill, .selectionFill, .selectedRow, .inactiveFill: .fill
            case _ where pair.id.hasPrefix("unread"): .dot
            case .separator: .line
            default: pair.use == .text ? .text : .outline
            }
    }
}

private struct ContrastSample: View {
    let result: ContrastResult

    var body: some View {
        let ink = result.foreground.swatch
        ZStack {
            Rectangle().fill(result.background.swatch)
            switch ContrastMark(result.pair) {
            case .text: Text("Aa").foregroundStyle(ink)
            case .outline: RoundedRectangle(cornerRadius: 4).strokeBorder(ink).padding(5)
            case .dot: Circle().fill(ink).frame(width: 7, height: 7)
            case .symbol: Image(systemName: "exclamationmark.triangle").foregroundStyle(ink).accessibilityHidden(true)
            case .line: Rectangle().fill(ink).frame(height: 1)
            case .fill: RoundedRectangle(cornerRadius: 4).fill(ink).padding(5)
            }
        }
        .frame(width: 40, height: 26)
        .clipShape(.rect(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.separator) }
    }
}
