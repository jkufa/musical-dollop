import MailApp
import SwiftUI

struct FeedbackPage: View {
    @Binding var state: PlaygroundState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SpecimenHeader(
                title: "Category label",
                detail: "Changes here also appear in \(PlaygroundPage.navigation.rawValue).")
            DesignCategoryPicker(appearance: $state.category)
            AppearancePair(increasedContrast: state.increasedContrast) {
                HStack(alignment: .top, spacing: 16) {
                    label("In the reader", highlighted: false)
                    label("Highlighted command", highlighted: true)
                }
                .padding(16)
            }
        }
        Specimen(
            title: "Problem label", detail: "problemSymbol colors the symbol. The message keeps the primary color.",
            increasedContrast: state.increasedContrast
        ) {
            DesignProblem("Couldn’t save the category. Try again.").padding(16)
        }
        Specimen(
            title: "Actions",
            detail: "The link, Send button and switch use the tint. macOS chooses the button’s label color.",
            increasedContrast: state.increasedContrast
        ) {
            DesignActions().padding(16)
        }
        VStack(alignment: .leading, spacing: 10) {
            SpecimenHeader(
                title: "Toasts", detail: "Dismiss a toast in either pane, then turn it back on here.")
            HStack(spacing: 16) {
                ForEach(PlaygroundToast.allCases) { toast in
                    Toggle(toast.rawValue, isOn: $state.toasts[includes: toast])
                }
            }
            AppearancePair(increasedContrast: state.increasedContrast) {
                VStack(spacing: 8) {
                    ForEach(PlaygroundToast.allCases) { toast in
                        ZStack {
                            specimen(toast).hidden()
                            if state.toasts.contains(toast) { specimen(toast) }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
        }
    }

    private func label(_ caption: String, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption).font(.callout).paneSecondary()
            DesignCategoryLabel("Travel", appearance: state.category, highlighted: highlighted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func specimen(_ toast: PlaygroundToast) -> some View {
        switch toast {
        case .confirmation:
            DesignToast("Settled", action: "Undo settle") { state.toasts.remove(toast) }
        case .error:
            DesignToast("Couldn’t save this change. Try again.", isError: true) { state.toasts.remove(toast) }
        }
    }
}
