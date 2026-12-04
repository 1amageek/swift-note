import SwiftUI

/// How contents go to new frames (Stage 3l).
public struct NoteFrameAnimation: Sendable, Hashable {
    enum Curve: Sendable, Hashable {
        case linear
        case spring(bounce: Double)
    }

    let curve: Curve
    /// Seconds.
    let duration: Double

    /// A spring: fast at once, and with a bounce a little past the place and back. It keeps
    /// the speed a content has: that of a drag it is released from, or of a motion it replaces.
    ///
    /// - Parameters:
    ///   - duration: about how long it takes to be there, in seconds.
    ///   - bounce: 0 for none, up to 1. A frame whose size moves never bounces.
    public static func spring(duration: Double = 0.26, bounce: Double = 0.2) -> NoteFrameAnimation {
        NoteFrameAnimation(curve: .spring(bounce: bounce.isFinite ? min(max(bounce, 0), 0.9) : 0), duration: duration)
    }

    public static func linear(duration: Double = 0.2) -> NoteFrameAnimation {
        NoteFrameAnimation(curve: .linear, duration: duration)
    }

    public static var `default`: NoteFrameAnimation { .spring() }

    private init(curve: Curve, duration: Double) {
        self.curve = curve
        self.duration = duration.isFinite ? max(duration, 0) : 0
    }

    /// How far from the end a content counts as there, in world points.
    private static let restDistance = 0.3

    private func spring(_ bounce: Double, bounces: Bool) -> Spring {
        Spring(duration: max(duration, 0.01), bounce: bounces ? bounce : 0)
    }

    /// Where a value is after `time`, starting `distance` before its target at `velocity`.
    func remaining(_ distance: Double, velocity: Double, time: Double, bounces: Bool) -> (distance: Double, velocity: Double) {
        guard duration > 0 else { return (0, 0) }
        switch curve {
        case .linear:
            let left = 1 - min(max(time / duration, 0), 1)
            return (distance * left, left > 0 ? distance / duration : 0)
        case .spring(let bounce):
            let spring = spring(bounce, bounces: bounces)
            return (
                distance - spring.value(target: distance, initialVelocity: velocity, time: time),
                spring.velocity(target: distance, initialVelocity: velocity, time: time)
            )
        }
    }

    /// When a value is there.
    func end(_ distance: Double, velocity: Double, bounces: Bool) -> Double {
        switch curve {
        case .linear: duration
        case .spring(let bounce):
            distance == 0 && velocity == 0
                ? 0
                : spring(bounce, bounces: bounces).settlingDuration(target: distance, initialVelocity: velocity, epsilon: Self.restDistance)
        }
    }
}
