import CoreGraphics
import Testing
@testable import NoteCore

/// Stage 3l: the values of a motion.
@Suite("Frame motion")
struct FrameMotionTests {
    private let target = CGRect(x: 200, y: 100, width: 300, height: 150)

    private func motion(_ animation: NoteFrameAnimation, velocity: CGVector = .zero, animatesSize: Bool = false) -> FrameMotion<String> {
        FrameMotion(animation: animation, start: ["a": .init(frame: CGRect(x: 0, y: 0, width: 100, height: 50), velocity: velocity, animatesSize: animatesSize)])
    }

    private func x(_ motion: FrameMotion<String>, at time: Double) -> CGFloat {
        var motion = motion
        motion.time = time
        return motion.place("a", target: target)?.frame.minX ?? .nan
    }

    @Test("Origins move evenly; a size moves only when the app says so (M-1, M-3)")
    func linear() {
        var even = motion(.linear(duration: 1), animatesSize: true)
        even.time = 0.25
        #expect(even.place("a", target: target)?.frame == CGRect(x: 50, y: 25, width: 150, height: 75))
        var fixed = motion(.linear(duration: 1))
        fixed.time = 0.25
        #expect(fixed.place("a", target: target)?.frame == CGRect(x: 50, y: 25, width: 300, height: 150))
        fixed.time = 1
        #expect(fixed.place("a", target: target)?.frame == target && fixed.end { _ in target } == 1)
        #expect(fixed.place("b", target: target) == nil)
    }

    @Test("A spring is fast at once, goes a little past the place and back, and ends there; one whose size moves does not go past it (M-1, M-3)")
    func spring() {
        let spring = motion(.spring(duration: 0.26, bounce: 0.2))
        #expect(x(spring, at: 0.065) > 60, "a quarter of the time is more than a quarter of the way: \(x(spring, at: 0.065))")
        #expect(x(spring, at: 0.13) > 140)
        let path = stride(from: 0.0, to: 1.0, by: 0.005).map { x(spring, at: $0) }
        #expect((path.max() ?? 0) > 200.5 && (path.max() ?? 0) < 215, "\(path.max() ?? 0)")
        let end = spring.end { _ in target }
        #expect(end > 0.2 && end < 0.8 && abs(x(spring, at: end) - 200) < 0.5, "\(end)")
        let sized = motion(.spring(duration: 0.26, bounce: 0.2), animatesSize: true)
        #expect(stride(from: 0.0, to: 1.0, by: 0.005).allSatisfy { x(sized, at: $0) <= 200.01 })
    }

    @Test("A speed is kept: forward it is there sooner, away it turns round; a motion that replaces another goes on at its speed (M-2)")
    func speed() {
        let rest = motion(.spring()), forward = motion(.spring(), velocity: CGVector(dx: 2000, dy: 0)), away = motion(.spring(), velocity: CGVector(dx: -2000, dy: 0))
        #expect(x(forward, at: 0.04) > x(rest, at: 0.04) && x(away, at: 0.01) < 0, "\(x(away, at: 0.01))")
        #expect(abs(x(away, at: away.end { _ in target }) - 200) < 1)
        var running = rest
        running.time = 0.06
        let place = running.place("a", target: target)
        #expect((place?.velocity.dx ?? 0) > 500)
        #expect(motion(.spring(duration: 0)).end { _ in target } >= 0)
    }

    @Test("A motion starts where contents are drawn: at rest, on the way, or where an operation left them; it ends and is stopped (M-1, M-2, M-5)", .timeLimit(.minutes(1)))
    @MainActor
    func starts() async throws {
        let state = SurfaceState<String>()
        let frames = ["a": CGRect(x: 0, y: 0, width: 10, height: 10), "b": CGRect(x: 50, y: 0, width: 10, height: 10)]
        func go(_ from: CGFloat, _ animation: NoteFrameAnimation) {
            state.startFrameMotion(from: ["a": .init(frame: CGRect(x: from, y: 0, width: 10, height: 10))], to: { frames[$0] }, animation: animation)
        }
        #expect(state.drawnStarts(frames).mapValues(\.frame) == frames)
        go(1000, .linear(duration: 30))
        let drawn = state.drawnStarts(frames)
        #expect((drawn["a"]?.frame.minX ?? 0) > 900 && drawn["b"]?.frame == frames["b"])
        state.startFrameMotion(from: [:], to: { frames[$0] }, animation: .linear(duration: 30))
        #expect(state.frameMotion == nil, "nothing to move ends the motion")
        go(0, .spring())
        #expect(state.frameMotion == nil, "already there")
        go(500, .linear(duration: 0.02))
        try await Task.sleep(for: .milliseconds(200))
        #expect(state.frameMotion == nil && state.motionFrames { frames[$0] }.isEmpty)
        go(500, .linear(duration: 30))
        state.shutdown()
        #expect(state.frameMotion == nil)
    }
}
