import CoreGraphics
import Testing
@testable import NoteCore

/// The host's click count and the pointer gesture's press of one press arrive in either
/// order; whichever is second pairs with the first.
@Suite("Press pairing")
@MainActor
struct PressPairingTests {

    @Test("A second click is a double click whichever half arrives first")
    func eitherOrder() {
        let state = SurfaceState<String>()
        var doubleClicks = 0
        let point = CGPoint(x: 40, y: 50)

        // Host first.
        state.recordPress(clickCount: 1, at: point)
        state.surfacePressed(at: point) { doubleClicks += 1 }
        state.recordPress(clickCount: 2, at: point)
        state.surfacePressed(at: point) { doubleClicks += 1 }
        #expect(doubleClicks == 1)

        // Gesture first.
        state.surfacePressed(at: point) { doubleClicks += 1 }
        state.recordPress(clickCount: 1, at: point)
        state.surfacePressed(at: point) { doubleClicks += 1 }
        state.recordPress(clickCount: 2, at: point)
        #expect(doubleClicks == 2)
    }

    @Test("A press only the host saw does not pair with a later press elsewhere")
    func unpairedHostPress() {
        let state = SurfaceState<String>()
        var doubleClicks = 0
        // A double click on a live editor: the surface's gesture never sees it.
        state.recordPress(clickCount: 2, at: CGPoint(x: 200, y: 200))
        // Then a single press on the surface, gesture first.
        state.surfacePressed(at: CGPoint(x: 40, y: 50)) { doubleClicks += 1 }
        state.recordPress(clickCount: 1, at: CGPoint(x: 40, y: 50))
        #expect(doubleClicks == 0)
        // Gesture first again: the next press pairs with its own count, not a stale one.
        state.surfacePressed(at: CGPoint(x: 40, y: 50)) { doubleClicks += 1 }
        state.recordPress(clickCount: 2, at: CGPoint(x: 40, y: 50))
        #expect(doubleClicks == 1)
    }
}
