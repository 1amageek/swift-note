import CoreGraphics
import Testing
@testable import NoteCore

/// iOS two-finger pan and zoom arithmetic (Stage 2l N-TWO-1, N-TWO-2).
@Suite("Two-finger pan and zoom")
struct TwoFingerTrackerTests {

    static let limits: ClosedRange<CGFloat> = 0.1...8

    static func apply(_ step: TwoFingerTracker.Step?, to viewport: Viewport) -> Viewport {
        guard let step else { return viewport }
        return viewport.panned(by: step.pan).zoomed(by: step.zoom, anchor: step.anchor, limits: limits)
    }

    static func screen(_ world: CGPoint, _ viewport: Viewport) -> CGPoint {
        CGPoint(x: world.x * viewport.zoom + viewport.offset.x, y: world.y * viewport.zoom + viewport.offset.y)
    }

    @Test("Moving, spreading and pinching at once keeps the world point under the midpoint, and zoom follows the distance")
    func pointStaysUnderFingers() {
        var tracker = TwoFingerTracker()
        var viewport = Viewport(offset: CGPoint(x: 30, y: -40), zoom: 1.5)
        var a = CGPoint(x: 300, y: 800), b = CGPoint(x: 420, y: 820)
        #expect(tracker.update(a, b) == nil, "the first update only records")
        let start = viewport.screenToWorld(CGPoint(x: 360, y: 810))
        let startZoom = viewport.zoom
        let startDistance = hypot(b.x - a.x, b.y - a.y)
        for step in 1...40 {
            // Both fingers move down and right while spreading, with some wobble.
            let t = CGFloat(step)
            a = CGPoint(x: 300 - t * 2 + (step % 3 == 0 ? 1 : 0), y: 800 + t * 4)
            b = CGPoint(x: 420 + t * 3, y: 820 + t * 5 - (step % 2 == 0 ? 1 : 0))
            viewport = Self.apply(tracker.update(a, b), to: viewport)
        }
        let midpoint = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let shown = Self.screen(start, viewport)
        #expect(abs(shown.x - midpoint.x) < 1e-6 && abs(shown.y - midpoint.y) < 1e-6, "\(shown) vs \(midpoint)")
        #expect(abs(viewport.zoom - startZoom * hypot(b.x - a.x, b.y - a.y) / startDistance) < 1e-9)
    }

    @Test("A pure two-finger drag pans by the midpoint's motion; a clamped zoom still keeps the point")
    func panAndClamp() {
        var tracker = TwoFingerTracker()
        _ = tracker.update(CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100))
        let step = tracker.update(CGPoint(x: 100, y: 60), CGPoint(x: 200, y: 60))
        #expect(step == TwoFingerTracker.Step(pan: CGSize(width: 0, height: -40), zoom: 1, anchor: CGPoint(x: 150, y: 60)))

        var viewport = Viewport(offset: .zero, zoom: 7.5)
        let world = viewport.screenToWorld(CGPoint(x: 150, y: 60))
        viewport = Self.apply(tracker.update(CGPoint(x: 0, y: 60), CGPoint(x: 300, y: 80)), to: viewport)
        #expect(viewport.zoom == 8, "clamped")
        let shown = Self.screen(world, viewport)
        #expect(abs(shown.x - 150) < 1e-9 && abs(shown.y - 70) < 1e-9, "the point follows the midpoint")
    }

    @Test("The first step includes the motion and spread reported at recognition: the point under the fingers then follows them")
    func catchUpFromTouchDown() {
        var viewport = Viewport(offset: CGPoint(x: 10, y: 20), zoom: 1)
        // Touch-down: (100, 100) and (200, 100); recognized after moving 12 down and
        // spreading to 120 apart.
        let world = viewport.screenToWorld(CGPoint(x: 150, y: 100))
        var tracker = TwoFingerTracker()
        let step = tracker.begin(CGPoint(x: 90, y: 112), CGPoint(x: 210, y: 112), translation: CGSize(width: 0, height: 12), scale: 1.2)
        viewport = Self.apply(step, to: viewport)
        let shown = Self.screen(world, viewport)
        #expect(abs(shown.x - 150) < 1e-9 && abs(shown.y - 112) < 1e-9)
        #expect(abs(viewport.zoom - 1.2) < 1e-12)
        let next = tracker.update(CGPoint(x: 90, y: 122), CGPoint(x: 210, y: 122))
        #expect(next?.pan == CGSize(width: 0, height: 10) && next?.zoom == 1, "then steps follow from there")
    }

    @Test("After a reset the next update starts again without a jump")
    func resetRebaselines() {
        var tracker = TwoFingerTracker()
        _ = tracker.update(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0))
        tracker.reset()
        #expect(tracker.update(CGPoint(x: 500, y: 500), CGPoint(x: 700, y: 500)) == nil)
        let step = tracker.update(CGPoint(x: 500, y: 510), CGPoint(x: 700, y: 510))
        #expect(step?.pan == CGSize(width: 0, height: 10) && step?.zoom == 1)
    }
}
