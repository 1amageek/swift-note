import CoreGraphics
import Foundation
import Observation
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3c: viewport commands (V-1, V-2), motion (V-3..V-5) and switches (V-6).
@Suite("Note viewport controller")
@MainActor
struct NoteViewportControllerTests {

    struct Item: Identifiable {
        let id: String
        var frame: CGRect
        var angle: Angle = .zero
    }

    /// A controller attached to a state and an index of `items`, on a 400 x 300 note.
    static func attached(_ items: [Item]) -> (NoteViewportController<String>, SurfaceState<String>) {
        var declaration = NoteDeclaration<String>()
        NoteContents(items, frame: \.frame) { _ in EmptyView() }.rotation(\.angle)._declare(into: &declaration)
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        let state = SurfaceState<String>()
        state.surfaceSize = CGSize(width: 400, height: 300)
        let controller = NoteViewportController<String>()
        controller.attach(state: state, index: index, limits: 0.1...4)
        // The index is held weakly by the controller; keep it alive with the state.
        retained.append(index)
        return (controller, state)
    }

    static var retained: [AnyObject] = []

    static func close(_ a: Viewport, _ b: Viewport) -> Bool {
        abs(a.offset.x - b.offset.x) < 1e-6 && abs(a.offset.y - b.offset.y) < 1e-6 && abs(a.zoom - b.zoom) < 1e-9
    }

    @Test("Commands at once: set clamps, pan, zoom about the center, fit, center; failures change nothing (V-1, V-2)")
    func commands() {
        let (controller, state) = Self.attached([
            Item(id: "a", frame: CGRect(x: 0, y: 0, width: 100, height: 100)),
            Item(id: "b", frame: CGRect(x: 300, y: 100, width: 100, height: 100)),
        ])
        #expect(controller.set(Viewport(offset: .zero, zoom: 10)))
        #expect(state.viewport.zoom == 4, "clamped")
        #expect(controller.set(Viewport()))
        #expect(controller.pan(by: CGSize(width: 10, height: -5)))
        #expect(state.viewport.offset == CGPoint(x: 10, y: -5))
        #expect(controller.zoom(by: 2))
        // The center (200, 150) stays: offset = 200 - (200 - 10) * 2 = -180, 150 - (150 + 5) * 2 = -160.
        #expect(Self.close(state.viewport, Viewport(offset: CGPoint(x: -180, y: -160), zoom: 2)))
        // Fit all (0...400, 0...200) with 40 padding in 400 x 300: zoom min(320/400, 220/200) = 0.8.
        #expect(controller.fit(padding: 40))
        #expect(Self.close(state.viewport, Viewport(offset: CGPoint(x: 200 - 200 * 0.8, y: 150 - 100 * 0.8), zoom: 0.8)))
        #expect(controller.center(on: "b", zoom: 2))
        #expect(Self.close(state.viewport, Viewport(offset: CGPoint(x: 200 - 350 * 2, y: 150 - 150 * 2), zoom: 2)))
        let before = state.viewport
        #expect(!controller.center(on: "missing"))
        #expect(!controller.fit(["missing"]))
        #expect(state.viewport == before)
        #expect(!NoteViewportController<String>().fit(), "not attached")
    }

    @Test("The target of a fit or a centering is returned without moving; a zoom given is kept, clamped (V-7)")
    func targets() {
        let (controller, state) = Self.attached([
            Item(id: "a", frame: CGRect(x: 0, y: 0, width: 100, height: 100)),
            Item(id: "b", frame: CGRect(x: 300, y: 100, width: 100, height: 100)),
        ])
        let before = state.viewport
        // All (0...400, 0...200) in 400 x 300 with 40 padding: zoom 0.8, the bounds' middle (200, 100) centered.
        let fitted = controller.viewport(fitting: nil, padding: 40)
        #expect(fitted.map { Self.close($0, Viewport(offset: CGPoint(x: 200 - 200 * 0.8, y: 150 - 100 * 0.8), zoom: 0.8)) } == true)
        #expect(state.viewport == before, "nothing moved")
        #expect(controller.fit(padding: 40) && state.viewport == fitted, "fit moves to the same viewport")
        // At a zoom given: the bounds of a and b centered at that zoom.
        let zoomed = controller.viewport(fitting: ["a", "b"], zoom: 2)
        #expect(zoomed.map { Self.close($0, Viewport(offset: CGPoint(x: 200 - 200 * 2, y: 150 - 100 * 2), zoom: 2)) } == true)
        #expect(controller.viewport(fitting: ["a"], zoom: 9)?.zoom == 4, "clamped")
        let centered = controller.viewport(centeredOn: CGPoint(x: 50, y: 50), zoom: 0.5)
        #expect(centered.map { Self.close($0, Viewport(offset: CGPoint(x: 200 - 25, y: 150 - 25), zoom: 0.5)) } == true)
        #expect(controller.viewport(centeredOn: CGPoint(x: 50, y: 50))?.zoom == state.viewport.zoom, "the current zoom")
        #expect(controller.viewport(fitting: ["missing"]) == nil)
        #expect(controller.viewport(fitting: nil, zoom: .nan) == nil)
        #expect(controller.viewport(centeredOn: CGPoint(x: CGFloat.infinity, y: 0)) == nil)
        #expect(controller.viewport(centeredOn: .zero, zoom: 0) == nil)
        #expect(NoteViewportController<String>().viewport(centeredOn: .zero) == nil, "not attached")
    }

    @Test("A reader of the viewport from before the note attached the controller hears it (V-4)")
    func observedBeforeAttachment() {
        let controller = NoteViewportController<String>()
        final class Flag: @unchecked Sendable { var fired = false }
        let attached = Flag()
        withObservationTracking { _ = controller.viewport } onChange: { attached.fired = true }
        let state = SurfaceState<String>()
        state.surfaceSize = CGSize(width: 400, height: 300)
        let index = ContentIndex<String>(cellSize: 64)
        Self.retained.append(index)
        controller.attach(state: state, index: index, limits: 0.1...4)
        #expect(attached.fired)
        let moved = Flag()
        withObservationTracking { _ = controller.viewport } onChange: { moved.fired = true }
        #expect(controller.set(Viewport(offset: CGPoint(x: 5, y: 5), zoom: 2)))
        #expect(moved.fired)
        let again = Flag()
        withObservationTracking { _ = controller.size } onChange: { again.fired = true }
        controller.attach(state: state, index: index, limits: 0.1...4)
        #expect(!again.fired, "attaching again to the same state changes nothing")
    }

    @Test("Fit uses rotated bounds (V-2, RT-1)")
    func fitRotated() {
        let (controller, state) = Self.attached([Item(id: "bar", frame: CGRect(x: 0, y: 0, width: 200, height: 20), angle: .degrees(90))])
        #expect(controller.fit(padding: 0))
        // Rotated bounds 20 x 200 about (100, 10): zoom min(400/20, 300/200) = 1.5.
        #expect(abs(state.viewport.zoom - 1.5) < 1e-9)
    }

    @Test("An animation ends exactly at its target; a new command replaces it; a user pan stops it (V-3)")
    func animation() async {
        let (controller, state) = Self.attached([Item(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10))])
        let target = Viewport(offset: CGPoint(x: 100, y: 50), zoom: 2)
        #expect(controller.set(target, animation: .easeInOut(duration: 0.1)))
        #expect(state.viewport != target, "not at once")
        // Long deadlines: the end state is checked, not the latency (a loaded test host
        // can hold the main actor).
        await Self.waitUntil(timeout: 30) { state.viewport == target }
        #expect(state.viewport == target)

        let second = Viewport(offset: CGPoint(x: -50, y: 0), zoom: 1)
        #expect(controller.set(Viewport(offset: .zero, zoom: 3), animation: .linear(duration: 0.3)))
        await Self.pause(40)
        #expect(controller.set(second, animation: .linear(duration: 0.1)))
        await Self.waitUntil(timeout: 30) { state.viewport == second }
        #expect(state.viewport == second, "the second command replaced the first")

        #expect(controller.set(Viewport(offset: CGPoint(x: 500, y: 500), zoom: 1), animation: .linear(duration: 0.5)))
        await Self.pause(60)
        state.pan(by: CGSize(width: 1, height: 0))
        let stopped = state.viewport
        await Self.pause(150)
        #expect(state.viewport == stopped, "a user pan stopped the animation where it was")
    }

    @Test("Viewport events alternate and the binding is written once, when the motion ends (V-4, V-5)")
    func eventsAndBinding() async {
        let (controller, state) = Self.attached([Item(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10))])
        var events: [NoteInteractionEvent<String>] = []
        var writes: [Viewport] = []
        var stored = Viewport()
        state.interactionHandler = { events.append($0) }
        state.viewportBinding = Binding(get: { stored }, set: { stored = $0; writes.append($0) })
        let target = Viewport(offset: CGPoint(x: 30, y: 0), zoom: 1)
        controller.set(target, animation: .linear(duration: 0.1))
        #expect(controller.isMoving)
        // The order of events is checked, not their latency: a long deadline, since window
        // tests on the main actor can hold it for seconds while this test waits.
        await Self.waitUntil(timeout: 30) { !state.isViewportMoving }
        #expect(events == [.began(.viewport), .ended(.viewport, committed: true)])
        #expect(writes == [target], "written once, at the end")
        state.pan(by: CGSize(width: 5, height: 0))
        state.pan(by: CGSize(width: 5, height: 0))
        await Self.waitUntil(timeout: 30) { !state.isViewportMoving }
        #expect(events.count == 4 && events[2] == .began(.viewport) && events[3] == .ended(.viewport, committed: true), "\(events)")
        #expect(writes.count == 2)
    }

    @Test("A stalled main actor does not leave a stale idle latch: events still alternate (V-5)")
    func stalledMainActor() async {
        let (controller, state) = Self.attached([Item(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10))])
        var events: [NoteInteractionEvent<String>] = []
        state.interactionHandler = { events.append($0) }
        controller.set(Viewport(offset: CGPoint(x: 30, y: 0), zoom: 1), animation: .linear(duration: 0.1))
        // Let a few frames run (each re-arms the 120 ms latch), then hold the main actor
        // past the animation and the latch: the latch's sleep ends before the last frame
        // re-arms (and cancels) it.
        await Self.pause(30)
        Self.holdMainActor(0.3)
        await Self.waitUntil(timeout: 30) { !state.isViewportMoving }
        // One continuous pan, 40 ms apart (inside the 120 ms latch): a stale latch would
        // end it in the middle, and the next step would begin another motion.
        for _ in 0..<6 {
            state.pan(by: CGSize(width: 5, height: 0))
            await Self.pause(40)
        }
        await Self.waitUntil(timeout: 30) { !state.isViewportMoving }
        await Self.pause(200)
        #expect(events == [
            .began(.viewport), .ended(.viewport, committed: true),
            .began(.viewport), .ended(.viewport, committed: true),
        ], "\(events)")
    }

    @Test("Pan and zoom switches turn off the user's input only (V-6)")
    func switches() {
        let (controller, state) = Self.attached([Item(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10))])
        state.allowsPan = false
        state.allowsZoom = false
        state.pan(by: CGSize(width: 10, height: 0))
        state.zoom(by: 2, anchor: .zero, limits: 0.1...4)
        #expect(state.viewport == Viewport())
        #expect(controller.pan(by: CGSize(width: 10, height: 0)))
        #expect(controller.zoom(by: 2))
        #expect(state.viewport != Viewport(), "commands still move the viewport")
    }

    @Test("The animation curve starts at 0 and ends exactly at 1; interpolation ends at the target")
    func curve() {
        for animation in [NoteViewportAnimation.linear(duration: 0.2), .easeInOut(duration: 0.2)] {
            #expect(animation.progress(at: 0) == 0 && animation.progress(at: 0.2) == 1 && animation.progress(at: 5) == 1)
        }
        let a = Viewport(offset: CGPoint(x: 1, y: 2), zoom: 0.5), b = Viewport(offset: CGPoint(x: 9, y: 8), zoom: 2)
        #expect(NoteViewportAnimation.interpolate(a, b, progress: 1) == b)
        #expect(NoteViewportAnimation.interpolate(a, b, progress: 0) == a)
        #expect(abs(NoteViewportAnimation.interpolate(a, b, progress: 0.5).zoom - 1) < 1e-9, "geometric zoom")
    }

    /// Blocks the calling (main) thread without suspending, as a long synchronous main
    /// thread job does.
    static func holdMainActor(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    static func pause(_ milliseconds: Int) async {
        do {
            try await Task.sleep(for: .milliseconds(milliseconds))
        } catch {
            Issue.record("the pause was cancelled: \(error)")
        }
    }

    static func waitUntil(timeout: Double = 1, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .milliseconds(Int(timeout * 1000))
        while !condition(), ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
        }
    }
}
