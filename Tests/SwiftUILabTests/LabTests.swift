import SwiftUI
import Testing

@testable import SwiftUILab

@MainActor
struct LabTests {
    @Test func eachLessonFitsInTheSmallWindowAndHasAnExample() {
        _ = NSApplication.shared
        var lab = LabSession()
        for lesson in Lesson.allCases {
            #expect(lab.lesson == lesson)
            #expect(!lab.example(reduceMotion: false).isEmpty)
            let host = NSHostingController(rootView: LabWindow(session: lab))
            let minimum = host.sizeThatFits(in: .zero)
            #expect(minimum.width <= 980)
            #expect(minimum.height <= 620)
            lab.lesson = lesson.next
        }
        #expect(lab.lesson == .layout)
    }

    @Test func stacksShowTheirActualDimensionAndOnlyUseSpacingWhenApplicable() {
        var lab = LabSession()
        lab.layout.alignment = .trailing
        lab.layout.spacing = 23
        for stack in StackOptions.Stack.allCases {
            lab.layout.stack = stack
            lab.layout.coverSize = lab.layout.sizeRange.upperBound
            let code = lab.example(reduceMotion: false)
            #expect(code.hasPrefix(stack.rawValue))
            #expect(code.contains(".trailing"))
            #expect(code.contains(lab.layout.coverSize.literal))
            #expect(code.contains("spacing: 23") == (stack != .layered))
        }
    }

    @Test func modifierOrderAndTogglesDriveTheExample() {
        var lab = LabSession(lesson: .modifiers)
        let initial = lab.modifiers.order
        lab.modifiers.move(.padding, by: -1)
        lab.modifiers.move(.shadow, by: 1)
        #expect(lab.modifiers.order == initial)
        lab.modifiers.move(.background, by: -1)
        lab.modifiers.enabled[includes: .clipShape] = false
        let code = lab.example(reduceMotion: false)
        #expect(code.hasPrefix("StoryCard()\n    .background(Color.paper)\n    .padding("))
        #expect(!code.contains("clipShape"))
        #expect(lab.discovery != nil)
        lab.resetLesson()
        #expect(lab.modifiers == ModifierOptions())
    }

    @Test func gestureUsesRelativeCoordinatesAndClampsDragsOutsideTheCanvas() {
        var sky = Sky()
        let size = CGSize(width: 500, height: 250)
        sky.place(at: CGPoint(x: 200, y: 50), in: size)
        #expect(sky.sun == UnitPoint(x: 0.4, y: 0.2))
        sky.place(at: .zero, in: .zero)
        #expect(sky.sun == UnitPoint(x: 0.4, y: 0.2))
        sky.place(at: CGPoint(x: -15, y: 320), in: size)
        #expect(sky.sun == .bottomLeading)
    }

    @Test func reduceMotionOverridesTheSelectedAnimationAndCode() {
        var lab = LabSession(lesson: .motion)
        for curve in MotionOptions.Curve.allCases {
            lab.motion.curve = curve
            #expect(lab.motion.animation(reduceMotion: true) == nil)
            #expect(lab.example(reduceMotion: true).contains(".animation(nil,"))
            #expect((lab.motion.animation(reduceMotion: false) == nil) == (curve == .instant))
        }
    }

    @Test func theShelfReusesTheCustomStyleAndExportsItWithoutDisablingTheButtons() {
        var lab = LabSession(lesson: .buttons)
        lab.button = ButtonOptions(style: .outline, scale: 0.8, disabled: true)
        #expect(lab.example(reduceMotion: false).contains(".disabled(true)"))
        lab.lesson = .theme
        #expect(lab.shelfButton == ButtonOptions(style: .outline, content: .icon, scale: 0.8))
        #expect(lab.themeSource.contains("var outline = true"))
        #expect(lab.themeSource.contains("var scale: CGFloat = 0.8"))
    }

    @Test func applyingAndResettingAThemePreservesStoryState() {
        var lab = LabSession(lesson: .theme)
        lab.saved[includes: .ridge] = true
        lab.expanded = true
        lab.layout.stack = .layered
        lab.theme = ReadingTheme.Preset.mono.theme
        lab.localTheme = true
        #expect(lab.example(reduceMotion: false).contains("ShelfRow"))
        let source = lab.themeSource
        #expect(source.contains("var typeface: Font.Design = .monospaced"))
        #expect(source.contains("var corner: CGFloat = 3"))
        #expect(source.contains("@Entry var readingTheme"))
        #expect(source.contains("@Environment(\\.readingTheme)"))
        lab.resetLesson()
        #expect(lab.theme == ReadingTheme())
        #expect(!lab.localTheme)
        #expect(lab.saved == [.ridge])
        #expect(lab.expanded)
        #expect(lab.layout.stack == .layered)
    }
}
