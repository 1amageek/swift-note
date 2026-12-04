import CoreGraphics
import Testing
@testable import NoteCore

/// Stage 3l: the values of a motion.
@Suite("Frame motion")
struct FrameMotionTests {
    @Test("Origins move, a container's size too, another content has its new size at once; the end is exact (M-1, M-3)")
    func values() {
        var motion = FrameMotion(animation: .linear(duration: 1), start: ["a": CGRect(x: 0, y: 0, width: 100, height: 50)])
        let target = CGRect(x: 200, y: 100, width: 300, height: 150)
        motion.progress = 0.25
        #expect(motion.frame("a", target: target, sizeFollows: true) == CGRect(x: 50, y: 25, width: 150, height: 75))
        #expect(motion.frame("a", target: target, sizeFollows: false) == CGRect(x: 50, y: 25, width: 300, height: 150))
        #expect(motion.frame("b", target: target, sizeFollows: false) == nil)
        motion.progress = 1
        #expect(motion.frame("a", target: target, sizeFollows: true) == nil, "at the end the app's frame is drawn")
    }

    @Test("A motion starts where contents are drawn: their frame, on the way, or where an operation left them (M-2)", .timeLimit(.minutes(1)))
    @MainActor
    func starts() async throws {
        let state = SurfaceState<String>()
        let frames = ["a": CGRect(x: 0, y: 0, width: 10, height: 10), "b": CGRect(x: 50, y: 0, width: 10, height: 10)]
        #expect(state.drawnFrames(frames) { _ in false } == frames)
        state.startFrameMotion(from: ["a": CGRect(x: 1000, y: 0, width: 10, height: 10)], animation: .linear(duration: 30))
        let drawn = state.drawnFrames(frames) { _ in false }
        #expect((drawn["a"]?.minX ?? 0) > 900 && drawn["b"] == frames["b"])
        state.startFrameMotion(from: [:], animation: .linear(duration: 30))
        #expect(state.frameMotion == nil, "nothing to move ends the motion")
        state.startFrameMotion(from: ["a": .zero], animation: .linear(duration: 0.02))
        try await Task.sleep(for: .milliseconds(200))
        #expect(state.frameMotion == nil && state.motionFrames { _ in (.zero, false) }.isEmpty)
        state.startFrameMotion(from: ["a": .zero], animation: .linear(duration: 30))
        state.shutdown()
        #expect(state.frameMotion == nil)
    }
}
