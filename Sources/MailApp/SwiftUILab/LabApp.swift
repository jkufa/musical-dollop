import SwiftUI

@main
struct LabApp: App {
    var body: some Scene {
        Window("SwiftUI Lab", id: "lab") {
            LabWindow()
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
        }
        .defaultSize(width: 1160, height: 760)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

enum LabScreen {
    case lessons, gallery, playground

    init(arguments: [String]) {
        self =
            if arguments.contains("--playground") {
                .playground
            } else if arguments.contains("--gallery") {
                .gallery
            } else {
                .lessons
            }
    }
}

struct LabWindow: View {
    @State private var lab: LabSession
    @State private var screen: LabScreen
    @State private var playground = PlaygroundState()
    @State private var gallery = GalleryInbox()
    @State private var appearance = Appearance.system
    @State private var codeVisible = true
    @Environment(\.colorScheme) private var scheme

    init(session: LabSession = LabSession(), screen: LabScreen = LabScreen(arguments: CommandLine.arguments)) {
        _lab = State(initialValue: session)
        _screen = State(initialValue: screen)
    }

    var body: some View {
        switch screen {
        case .lessons: lessons
        case .gallery:
            InboxGallery(inbox: $gallery) { screen = .lessons }
                .frame(minWidth: 978, minHeight: 620)
                .ignoresSafeArea()
        case .playground:
            DesignPlayground(state: $playground) { screen = .lessons }
                .frame(minWidth: 978, minHeight: 620)
                .ignoresSafeArea()
        }
    }

    private var lessons: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 194)
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                stage
                Divider()
                SourcePane(lab: lab, visible: $codeVisible)
            }
            .frame(minWidth: 510, maxWidth: .infinity)
            Divider()
            Inspector(lab: $lab).frame(width: 272)
        }
        .frame(minHeight: 620)
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 9) {
                Image(systemName: "swift")
                    .accessibilityHidden(true)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(.orange.gradient, in: .rect(cornerRadius: 8))
                Text("SwiftUI Lab").font(.title3.bold())
            }
            .padding(.leading, 8)
            .padding(.top, 44)
            chapter("Fundamentals", lessons: [.layout, .modifiers, .motion, .drawing])
            chapter("Design system", lessons: [.buttons, .theme])
            VStack(alignment: .leading, spacing: 14) {
                destination("Design playground", symbol: "swatchpalette", screen: .playground)
                destination("Inbox gallery", symbol: "rectangle.on.rectangle.angled", screen: .gallery)
            }
            Spacer()
            Button("Reset all", systemImage: "arrow.counterclockwise") {
                lab = LabSession()
                gallery = GalleryInbox()
                playground = PlaygroundState()
                appearance = .system
                codeVisible = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.leading, 11)
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 10)
        .background(.regularMaterial)
    }

    private func destination(_ title: String, symbol: String, screen: LabScreen) -> some View {
        Button {
            self.screen = screen
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).accessibilityHidden(true).frame(width: 19)
                Text(title)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .font(.headline)
        .foregroundStyle(.tint)
        .padding(.leading, 10)
    }

    private func chapter(_ title: String, lessons: [Lesson]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .padding(.bottom, 4)
            ForEach(lessons, id: \.self) { lesson in
                let current = lab.lesson == lesson
                Button {
                    lab.lesson = lesson
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: lesson.symbol)
                            .accessibilityHidden(true)
                            .frame(width: 19)
                            .foregroundStyle(current ? Color.white : Color.accentColor)
                        Text(lesson.rawValue)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .foregroundStyle(current ? Color.white : Color.primary)
                    .background(current ? Color.accentColor : .clear, in: .rect(cornerRadius: 7))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Label("Live preview", systemImage: "rectangle.inset.filled")
                .font(.headline)
            Spacer()
            Picker("Preview appearance", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { mode in
                    Image(systemName: mode.symbol).tag(mode)
                        .accessibilityLabel(mode.rawValue)
                        .help(mode.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 124)
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .background(Color.paper)
    }

    private var stage: some View {
        ScrollView {
            StoryPreview(lab: $lab)
                .padding(30)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .background {
            Canvas { context, size in
                for xCoord in stride(from: 10.0, to: size.width, by: 20) {
                    for yCoord in stride(from: 10.0, to: size.height, by: 20) {
                        let dot = CGRect(x: xCoord, y: yCoord, width: 1.5, height: 1.5)
                        context.fill(Path(ellipseIn: dot), with: .color(.secondary.opacity(0.23)))
                    }
                }
            }
            .background(Color.workbench)
            .accessibilityHidden(true)
        }
        .environment(\.colorScheme, appearance.scheme ?? scheme)
    }
}

private enum Appearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
