import SwiftUI
import Testing

@testable import MailApp

@MainActor
@Suite(.serialized)
struct MotionTests {
    @Test func reduceMotionDisablesEveryTransitionInBothDensities() {
        for density in Density.allCases {
            let theme = MailTheme(density: density)
            let still = theme.motion(reduceMotion: true)
            #expect(still.feedback == nil)
            #expect(still.arrival == nil)
            #expect(still.disclosure == nil)
            #expect(still.completion == nil)
            #expect(still.rowDuration == 0)
            let regular = theme.motion(reduceMotion: false)
            #expect(regular.feedback != nil)
            #expect(regular.arrival != nil)
            #expect(regular.disclosure != nil)
            #expect(regular.completion != nil)
            #expect(regular.rowDuration == 0.18)
        }
    }

    @Test(arguments: FloatingArrival.Surface.allCases)
    func surfacesMoveOnlyWhenMotionIsAllowed(_ surface: FloatingArrival.Surface) {
        let theme = MailTheme(density: .comfortable)
        #expect(surface.animation(in: theme.motion(reduceMotion: true)) == nil)
        #expect(surface.animation(in: theme.motion(reduceMotion: false)) != nil)
        #expect(surface.start.opacity < 1 && abs(surface.start.offset) <= 6)
        if surface != .scrim { #expect(surface.start.opacity > 0) }
    }

    @Test(arguments: FloatingArrival.Surface.allCases)
    func surfacesCanStartAtRest(_ surface: FloatingArrival.Surface) throws {
        func image(when moves: Bool, reduceMotion: Bool, disabled: Bool) throws -> SurfaceImage {
            let view = stage(
                Box().modifier(FloatingArrival(surface: surface, when: moves))
                    .transaction { if disabled { $0.disablesAnimations = true } },
                reduceMotion: reduceMotion)
            defer { view.close() }
            return try view.image()
        }
        let plain = stage(Box())
        defer { plain.close() }
        let expected = try plain.image()
        let resting = try [
            image(when: false, reduceMotion: false, disabled: false),
            image(when: true, reduceMotion: true, disabled: false),
            image(when: true, reduceMotion: false, disabled: true),
        ]
        for image in resting { #expect(expected.changes(to: image, in: area) == nil) }
    }

    @Test(arguments: [(FloatingArrival.Surface.palette, -4.0), (.scrim, 0), (.toast, 4), (.clear, 6), (.status, 0)])
    func surfacesTravelFromTheirStartToRest(_ surface: FloatingArrival.Surface, distance: CGFloat) async throws {
        let path = rest.union(rest.offsetBy(dx: 0, dy: distance))
        let frames = try await arrival(of: Box(), as: surface)
        #expect(frames.first == path)
        #expect(frames.allSatisfy(path.contains))
    }

    @Test(arguments: FloatingArrival.Surface.allCases)
    func arrivingContentTakesItsFinalSizeAtOnce(_ surface: FloatingArrival.Surface) async throws {
        let frames = try await arrival(of: Box(shrinks: true), as: surface)
        #expect(!frames.isEmpty)
        #expect(frames.allSatisfy { $0.minX == rest.minX && $0.maxX == rest.maxX })
    }

    private let rest = CGRect(x: 10, y: 10, width: 20, height: 20)
    private let area = CGRect(x: 0, y: 0, width: 40, height: 40)

    private func stage(_ box: some View, reduceMotion: Bool = false) -> OffscreenSurface {
        OffscreenSurface(
            box.environment(\._accessibilityReduceMotion, reduceMotion)
                .frame(width: area.width, height: area.height)
                .background(.white),
            size: area.size, dark: false)
    }

    private func arrival(of box: Box, as surface: FloatingArrival.Surface) async throws -> [CGRect] {
        let plain = stage(Box())
        defer { plain.close() }
        let resting = try plain.image()
        let view = stage(box.modifier(FloatingArrival(surface: surface)))
        defer { view.close() }
        let deadline = ContinuousClock.now + .seconds(2)
        var frames: [CGRect] = []
        while let frame = try resting.changes(to: view.image(), in: area) {
            frames.append(frame)
            try #require(frames.count < RunLoop.minimumTurnsBeforeTimeout || ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
            RunLoop.letSwiftUIApplyPendingState()
        }
        return frames
    }
}

private struct Box: View {
    var shrinks = false
    @State private var appeared = false

    var body: some View {
        Rectangle().fill(.black).frame(width: shrinks && !appeared ? 30 : 20, height: 20)
            .onAppear { appeared = true }
    }
}
