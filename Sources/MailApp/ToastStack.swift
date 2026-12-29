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
    @State private var latestNotice: MailNotice?

    var body: some View {
        let expired = session.noticeExpired
        let visible = session.visibleNotice
        let feedback = theme.motion(reduceMotion: reduceMotion).feedback
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            if let warning {
                surface(nil) { NoticeContent(notice: warning, dismiss: dismissWarning) { EmptyView() } }
            }
            if let latestNotice, let feedback, expired {
                FadingToast(animation: feedback, content: content(.notice(latestNotice))) {
                    if self.latestNotice?.id == latestNotice.id { self.latestNotice = nil }
                }
                .id(latestNotice.id)
                .transition(.identity)
            }
            ForEach(session.toastsFromBottom.enumerated().reversed(), id: \.offset) { _, toast in
                surface(ToastResize(countsDown: toast.countsDown, animation: toast.advancesSend ? feedback : nil)) {
                    content(toast)
                }
                .transition(.identity)
            }
        }
        .frame(maxWidth: theme.toastWidth)
        .padding(.bottom, theme.toastBottomInset)
        .transaction(value: expired) { $0.animation = nil }
        .onAppear { restored = true }
        .onChange(of: visible?.id, initial: true) { _, _ in
            if !expired || reduceMotion { latestNotice = visible }
        }
        .onChange(of: reduceMotion) { _, _ in
            if expired { latestNotice = nil }
        }
    }

    private func surface(_ resize: ToastResize?, @ViewBuilder _ content: () -> some View) -> some View {
        SteadyToast(arrives: restored, resize: resize, content: content)
    }
}

struct ToastAction: View {
    static let clearance: CGFloat = 4
    let title: String
    let action: () -> Void
    @Environment(\.mailTheme) private var theme

    var body: some View {
        Button(action: action) {
            ToastActionTitle(title: title)
                .padding(.horizontal, Self.clearance)
                .frame(minHeight: theme.toolTarget)
                .contentShape(.rect)
        }
        .fixedSize()
        .padding(.horizontal, -Self.clearance)
    }
}

private struct ToastActionTitle: View {
    let title: String
    @Environment(\.toastButtonPressed) private var pressed
    @Environment(\.mailTheme) private var theme

    var body: some View {
        let color = theme.colors.floating.action
        Text(title).foregroundStyle(pressed ? color.strengthened : color)
    }
}

extension ContrastStyle {
    fileprivate var strengthened: Self {
        Self(standard: standard.mix(with: .primary, by: 0.5), increased: increased.mix(with: .primary, by: 0.5))
    }
}

private struct ToastButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mailTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        let legibleStrength = scheme == .dark ? 0.6 : 1
        configuration.label
            .environment(\.toastButtonPressed, configuration.isPressed)
            .background {
                shape.fill(theme.colors.floating.pressed).opacity(configuration.isPressed ? legibleStrength : 0)
            }
            .contentShape(.focusEffect, shape)
    }
}

private struct ToastMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration).buttonStyle(.borderless)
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

private struct FadingToast<Content: View>: View {
    let animation: Animation
    let content: Content
    let finished: () -> Void
    @State private var faded = false

    var body: some View {
        SteadyToast(arrives: false, resize: nil) { content.buttonStyle(InertButtonStyle()) }
            .opacity(faded ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(animation) {
                    faded = true
                } completion: {
                    finished()
                }
            }
    }
}

struct InertButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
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
    @Entry fileprivate var toastButtonPressed = false
}

extension View {
    func toastLabel(for phase: Toast.Phase) -> some View {
        modifier(ToastLabel(phase: phase))
    }

    func toastSurface(arrives: Bool = true, resize: ToastResize? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return
            self
            .buttonStyle(ToastButtonStyle())
            .menuStyle(ToastMenuStyle())
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background {
                FloatingSurface(shape: shape)
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .animation(resize?.animation, value: resize?.countsDown)
            }
            .accessibilityElement(children: .contain)
            .modifier(FloatingArrival(surface: .toast, when: arrives))
    }
}
