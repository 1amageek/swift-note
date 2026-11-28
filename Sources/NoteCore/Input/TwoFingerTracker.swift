import CoreGraphics

/// Turns successive positions of two fingers into viewport steps (Stage 2l N-TWO-1,
/// N-TWO-2): pan by the motion of their midpoint, then zoom by the ratio of their
/// distances around the new midpoint. Applied in that order, the world point under the
/// midpoint stays under it.
struct TwoFingerTracker: Sendable {

    /// One step: apply `pan`, then zoom by `zoom` around `anchor` (screen points).
    struct Step: Sendable, Equatable {
        var pan: CGSize
        var zoom: CGFloat
        var anchor: CGPoint
    }

    private var lastMidpoint: CGPoint?
    private var lastDistance: CGFloat = 0

    /// The step since the last update, or nil for the first update after a reset (it
    /// only records where the fingers are).
    mutating func update(_ a: CGPoint, _ b: CGPoint) -> Step? {
        let midpoint = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let distance = hypot(b.x - a.x, b.y - a.y)
        defer {
            lastMidpoint = midpoint
            lastDistance = distance
        }
        guard let lastMidpoint else { return nil }
        let zoom = lastDistance > 0.5 && distance > 0.5 ? distance / lastDistance : 1
        return Step(
            pan: CGSize(width: midpoint.x - lastMidpoint.x, height: midpoint.y - lastMidpoint.y),
            zoom: zoom,
            anchor: midpoint
        )
    }

    /// The first update of a gesture, recognized after the fingers already moved by
    /// `translation` (midpoint) and spread by `scale` (distance ratio) since they touched
    /// down: the step catches that up, so the content follows from the touch-down.
    mutating func begin(_ a: CGPoint, _ b: CGPoint, translation: CGSize, scale: CGFloat) -> Step {
        let midpoint = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let distance = hypot(b.x - a.x, b.y - a.y)
        let ratio = scale.isFinite && scale > 0 ? scale : 1
        lastMidpoint = CGPoint(x: midpoint.x - translation.width, y: midpoint.y - translation.height)
        lastDistance = distance / ratio
        guard let step = update(a, b) else { preconditionFailure("the baseline was just set") }
        return step
    }

    /// The fingers are no longer exactly two: the next update starts again.
    mutating func reset() {
        lastMidpoint = nil
        lastDistance = 0
    }
}
