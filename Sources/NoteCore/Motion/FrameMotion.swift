import CoreGraphics

/// Contents on their way from where they were drawn to the app's frames (Stage 3l M-1).
/// Only drawing follows it: the app's data, hit testing and edits use the app's frames.
struct FrameMotion<ID: Hashable & Sendable> {
    /// A content's frame and speed at the start.
    struct Start: Equatable {
        var frame: CGRect
        /// World points per second of the origin.
        var velocity: CGVector = .zero
        /// Its size moves too (M-3); otherwise it has its new size at once.
        var animatesSize = false
    }

    /// A content on its way.
    struct Place: Equatable {
        let frame: CGRect
        let velocity: CGVector
    }

    let animation: NoteFrameAnimation
    let start: [ID: Start]
    /// Seconds since the start.
    var time: Double = 0

    func place(_ id: ID, target: CGRect) -> Place? {
        guard let start = start[id] else { return nil }
        let bounces = !start.animatesSize
        func remaining(_ target: CGFloat, _ from: CGFloat, _ velocity: CGFloat = 0) -> (distance: Double, velocity: Double) {
            animation.remaining(Double(target - from), velocity: Double(velocity), time: time, bounces: bounces)
        }
        let x = remaining(target.minX, start.frame.minX, start.velocity.dx)
        let y = remaining(target.minY, start.frame.minY, start.velocity.dy)
        var size = target.size
        if start.animatesSize {
            size.width = max(1, target.width - CGFloat(remaining(target.width, start.frame.width).distance))
            size.height = max(1, target.height - CGFloat(remaining(target.height, start.frame.height).distance))
        }
        return Place(
            frame: CGRect(origin: CGPoint(x: target.minX - CGFloat(x.distance), y: target.minY - CGFloat(y.distance)), size: size),
            velocity: CGVector(dx: x.velocity, dy: y.velocity)
        )
    }

    /// When every content is there.
    func end(_ target: (ID) -> CGRect?) -> Double {
        var end = 0.0
        for (id, start) in start {
            guard let target = target(id) else { continue }
            let bounces = !start.animatesSize
            end = max(end, animation.end(Double(target.minX - start.frame.minX), velocity: Double(start.velocity.dx), bounces: bounces))
            end = max(end, animation.end(Double(target.minY - start.frame.minY), velocity: Double(start.velocity.dy), bounces: bounces))
            if start.animatesSize {
                end = max(end, animation.end(Double(target.width - start.frame.width), velocity: 0, bounces: false))
                end = max(end, animation.end(Double(target.height - start.frame.height), velocity: 0, bounces: false))
            }
        }
        // Also a spring that hardly settles ends.
        return min(end, 2)
    }
}
