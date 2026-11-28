import CoreGraphics
import Testing
@testable import NoteCore

@Suite("Viewport")
struct ViewportTests {

    @Test("World and screen conversions are inverse for points and rects", .timeLimit(.minutes(1)))
    func roundTrip() {
        let viewport = Viewport(offset: CGPoint(x: -120, y: 48), zoom: 1.75)
        let point = CGPoint(x: 31.5, y: -7)
        let back = viewport.screenToWorld(viewport.worldToScreen(point))
        #expect(abs(back.x - point.x) < 1e-9)
        #expect(abs(back.y - point.y) < 1e-9)

        let rect = CGRect(x: 10, y: 20, width: 30, height: 40)
        let screen = viewport.worldToScreen(rect)
        #expect(screen.width == 30 * 1.75)
        #expect(screen.origin.x == 10 * 1.75 - 120)
        let rectBack = viewport.screenToWorld(screen)
        #expect(abs(rectBack.minX - rect.minX) < 1e-9)
        #expect(abs(rectBack.height - rect.height) < 1e-9)
    }

    @Test("Zoom keeps the world point under the anchor fixed", .timeLimit(.minutes(1)))
    func anchoredZoom() {
        let viewport = Viewport(offset: CGPoint(x: 40, y: -10), zoom: 1)
        let anchor = CGPoint(x: 300, y: 200)
        let worldBefore = viewport.screenToWorld(anchor)
        let zoomed = viewport.zoomed(by: 2, anchor: anchor, limits: 0.1...4)
        let worldAfter = zoomed.screenToWorld(anchor)
        #expect(zoomed.zoom == 2)
        #expect(abs(worldAfter.x - worldBefore.x) < 1e-9)
        #expect(abs(worldAfter.y - worldBefore.y) < 1e-9)
    }

    @Test("Zoom is clamped to the limits", .timeLimit(.minutes(1)))
    func clamping() {
        let viewport = Viewport(zoom: 3)
        #expect(viewport.zoomed(by: 10, anchor: .zero, limits: 0.1...4).zoom == 4)
        #expect(viewport.zoomed(by: 0.001, anchor: .zero, limits: 0.1...4).zoom == 0.1)
    }

    @Test("Validity rejects nonfinite offsets and non-positive zoom", .timeLimit(.minutes(1)))
    func validity() {
        #expect(Viewport().isValid)
        #expect(!Viewport(zoom: 0).isValid)
        #expect(!Viewport(zoom: -1).isValid)
        #expect(!Viewport(zoom: .nan).isValid)
        #expect(!Viewport(offset: CGPoint(x: CGFloat.infinity, y: 0)).isValid)
    }

    @Test("Panning adds the screen delta to the offset", .timeLimit(.minutes(1)))
    func panning() {
        let panned = Viewport(offset: CGPoint(x: 1, y: 2), zoom: 2).panned(by: CGSize(width: 10, height: -5))
        #expect(panned.offset == CGPoint(x: 11, y: -3))
        #expect(panned.zoom == 2)
    }
}
