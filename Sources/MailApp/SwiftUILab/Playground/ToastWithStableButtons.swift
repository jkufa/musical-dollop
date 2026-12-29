import MailApp
import SwiftUI

struct ToastWithStableButtons: View, nonisolated Equatable {
    let toast: PlaygroundToast
    let dismiss: () -> Void

    var body: some View {
        switch toast {
        case .confirmation: DesignToast("Settled", action: "Undo settle", dismiss: dismiss)
        case .error: DesignToast("Couldn’t save this change. Try again.", isError: true, dismiss: dismiss)
        }
    }

    nonisolated static func == (left: Self, right: Self) -> Bool { left.toast == right.toast }
}
