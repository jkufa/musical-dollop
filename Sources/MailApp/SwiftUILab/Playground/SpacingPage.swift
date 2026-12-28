import MailApp
import MailCore
import SwiftUI

struct SpacingPage: View {
    let state: PlaygroundState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpecimenHeader(title: "Density", detail: "What changes between comfortable and compact")
            HStack(alignment: .top, spacing: 16) {
                DensityTable(current: state.density)
                RowGuides(density: state.density, catalog: state.catalog)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        MeasureTable(
            title: "Spacing and size", measures: state.catalog.measures.filter { $0.kind != .width },
            previewFont: state.catalog.fonts.first { $0.name == "previewFont" }?.font)
        MeasureTable(title: "Widths", measures: state.catalog.measures.filter { $0.kind == .width })
    }
}

private struct DensityTable: View {
    let current: Density

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(DensityComparison.varying) { comparison in
                VStack(alignment: .leading, spacing: 6) {
                    Text(comparison.name).font(.callout.monospaced())
                    ForEach(comparison.settings) { setting in
                        HStack(spacing: 8) {
                            Text(setting.density.rawValue).frame(width: 88, alignment: .leading)
                            Text(setting.measure.valueText).monospacedDigit().frame(width: 50, alignment: .trailing)
                            MeasureBar(measure: setting.measure).padding(.leading, 8)
                        }
                        .font(.callout)
                        .foregroundStyle(setting.density == current ? .primary : .secondary)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(14)
        .foundationPanel()
    }
}

private struct RowGuides: View {
    let density: Density
    let catalog: DesignCatalog

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DesignInboxRow(.conversation, density: density, selection: .ordinary, unread: true)
                .fixedSize(horizontal: false, vertical: true)
                .overlay { guides.accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 6) {
                if let inset { key(inset, color: .orange) }
                if let padding { key(padding, color: .blue) }
            }
            .padding(14)
        }
        .foundationPanel()
    }

    private var inset: DesignMeasure? { catalog.measure("rowInset") }
    private var padding: DesignMeasure? { catalog.measure("rowVerticalPadding") }

    private var guides: some View {
        ZStack {
            HStack(spacing: 0) {
                guide(.orange).frame(width: inset?.value)
                Spacer(minLength: 0)
                guide(.orange).frame(width: inset?.value)
            }
            .padding(.vertical, padding?.value)
            VStack(spacing: 0) {
                guide(.blue).frame(height: padding?.value)
                Spacer(minLength: 0)
                guide(.blue).frame(height: padding?.value)
            }
        }
    }

    private func guide(_ color: Color) -> some View { Rectangle().fill(color.opacity(0.22)) }

    private func key(_ measure: DesignMeasure, color: Color) -> some View {
        HStack(spacing: 8) {
            guide(color).border(color).frame(width: 12, height: 12)
            Text(measure.name).monospaced()
            Text(measure.valueText).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

extension DesignCatalog {
    func measure(_ name: String) -> DesignMeasure? { measures.first { $0.name == name } }
}

private struct MeasureTable: View {
    let title: String
    let measures: [DesignMeasure]
    var previewFont: Font?
    @State private var rulerWidth: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpecimenHeader(
                title: title,
                detail: scale == .full ? "Drawn at actual size, in points" : "Drawn at \(scale.text), in points")
            VStack(spacing: 0) {
                row {
                    Text("Token")
                } value: {
                    Text("Value")
                } ruler: {
                    RulerAxis(scale: scale, longest: longest, width: rulerWidth)
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.vertical, 8)
                ForEach(measures) { measure in
                    Divider()
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(measure.name).monospaced()
                            Text(measure.usage).foregroundStyle(.secondary)
                        }
                    } value: {
                        Text(measure.valueText).monospacedDigit()
                    } ruler: {
                        drawing(of: measure)
                    }
                    .font(.callout)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 14)
            .foundationPanel()
        }
    }

    private var longest: CGFloat { measures.map(\.value).max() ?? 0 }
    private var scale: RulerScale { .fitting(longest, in: rulerWidth) }

    @ViewBuilder private func drawing(of measure: DesignMeasure) -> some View {
        if measure.kind == .lines {
            Text(DesignMail.long.thread(unread: false).preview)
                .font(previewFont)
                .lineLimit(Int(measure.value), reservesSpace: true)
                .accessibilityHidden(true)
        } else {
            MeasureBar(measure: measure, scale: scale)
        }
    }

    private func row(
        @ViewBuilder token: () -> some View, @ViewBuilder value: () -> some View, @ViewBuilder ruler: () -> some View
    ) -> some View {
        HStack(spacing: 16) {
            token().frame(width: 250, alignment: .leading)
            value().frame(width: 56, alignment: .trailing)
            ruler()
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { rulerWidth = $0 }
        }
    }
}

extension View {
    fileprivate func foundationPanel() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator).allowsHitTesting(false) }
    }
}
