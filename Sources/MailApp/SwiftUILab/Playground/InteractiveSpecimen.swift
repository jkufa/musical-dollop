import SwiftUI

struct InteractiveSpecimen<Controls: View, Content: View>: View {
    let title: String
    let detail: String
    let increasedContrast: Bool
    let move: (Int) -> Void
    @ViewBuilder let controls: Controls
    @ViewBuilder let content: (_ takeFocus: @escaping () -> Void) -> Content
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpecimenHeader(title: title, detail: detail)
            if Controls.self != EmptyView.self {
                HStack(spacing: 16) { controls }
            }
            AppearancePair(increasedContrast: increasedContrast) {
                content { focused = true }.focusable(false)
            }
            .contentShape(.focusEffect, .rect(cornerRadius: 10))
            .focusable()
            .focused($focused)
            .onMoveCommand { direction in
                switch direction {
                case .up: move(-1)
                case .down: move(1)
                default: break
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }
}
