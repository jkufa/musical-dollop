import MailCore
import SwiftUI

enum Toast {
    case notice(MailNotice)
    case sending
    case countdown([Delivery])

    enum Phase: Hashable {
        case notice(String), sending, countdown
    }

    var phase: Phase {
        switch self {
        case .notice(let notice): .notice(notice.text)
        case .sending: .sending
        case .countdown: .countdown
        }
    }

    var countsDown: Bool { phase == .countdown }

    var advancesSend: Bool {
        guard case .notice(let notice) = self else { return !countsDown }
        return notice.confirmsSend
    }

    var expires: Bool {
        guard case .notice(let notice) = self else { return false }
        return !notice.isError
    }
}

extension SpaceSession {
    var toastsFromBottom: [Toast] {
        let pending = undoableSends
        return [
            pending.isEmpty ? nil : .countdown(pending),
            submittingSend == nil ? nil : .sending,
            visibleNotice.map(Toast.notice),
        ]
        .compactMap(\.self)
    }
}

struct ToastStack<Content: View>: View {
    let session: SpaceSession
    let warning: MailNotice?
    let dismissWarning: () -> Void
    @ViewBuilder let content: (Toast) -> Content
    @Environment(\.mailTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var restored = false

    var body: some View {
        let expired = session.noticeExpired
        let feedback = theme.motion(reduceMotion: reduceMotion).feedback
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            if let warning {
                surface(nil) { NoticeContent(notice: warning, dismiss: dismissWarning) { EmptyView() } }
            }
            ForEach(session.toastsFromBottom.enumerated().reversed(), id: \.offset) { _, toast in
                surface(ToastResize(countsDown: toast.countsDown, animation: toast.advancesSend ? feedback : nil)) {
                    content(toast)
                }
                .transition(toast.expires ? AnyTransition(ToastExpiry()) : .identity)
            }
        }
        .frame(maxWidth: theme.toastWidth)
        .padding(.bottom, theme.toastBottomInset)
        .animation(expired ? feedback : nil, value: expired)
        .onAppear { restored = true }
    }

    private func surface(_ resize: ToastResize?, @ViewBuilder _ content: () -> some View) -> some View {
        SteadyToast(arrives: restored, resize: resize, content: content)
            .transaction(value: session.noticeExpired) { $0.animation = nil }
    }
}

struct ToastAction: View {
    let title: String
    let action: () -> Void
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(minHeight: theme.toolTarget)
                .contentShape(.rect)
        }
        .foregroundStyle(theme.colors.action)
        .fixedSize()
    }
}

struct ToastResize {
    let countsDown: Bool
    let animation: Animation?
}

private struct SteadyToast<Content: View>: View {
    let arrives: Bool
    let resize: ToastResize?
    @ViewBuilder let content: Content
    @State private var shown = false

    var body: some View {
        HStack { content }
            .environment(\.toastChangesInPlace, shown)
            .toastSurface(arrives: arrives, resize: resize)
            .onAppear { shown = true }
    }
}

private struct ToastExpiry: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let leaving = phase == .didDisappear
        content
            .opacity(leaving ? 0 : 1)
            .environment(\.toastFading, leaving)
            .allowsHitTesting(!leaving)
            .accessibilityHidden(leaving)
    }
}

struct ExpiringButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ExpiringButton(configuration: configuration)
    }
}

private struct ExpiringButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @Environment(\.toastFading) private var fading

    var body: some View {
        if fading {
            configuration.label.transition(.identity)
        } else {
            Button(configuration).buttonStyle(.borderless).transition(.identity)
        }
    }
}

private struct ToastLabel: ViewModifier {
    let phase: Toast.Phase
    @Environment(\.toastChangesInPlace) private var changesInPlace

    func body(content: Content) -> some View {
        content
            .modifier(FloatingArrival(surface: .status, when: changesInPlace))
            .id(phase)
            .accessibilitySortPriority(1)
    }
}

extension EnvironmentValues {
    @Entry fileprivate var toastChangesInPlace = false
    @Entry var toastFading = false
}

extension View {
    func toastLabel(for phase: Toast.Phase) -> some View {
        modifier(ToastLabel(phase: phase))
    }

    func toastSurface(arrives: Bool = true, resize: ToastResize? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return
            self
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background {
                shape.fill(.regularMaterial).shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .separatorOutline(in: shape)
                    .animation(resize?.animation, value: resize?.countsDown)
            }
            .accessibilityElement(children: .contain)
            .modifier(FloatingArrival(surface: .toast, when: arrives))
    }
}
