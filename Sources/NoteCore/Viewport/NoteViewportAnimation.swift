import Foundation

/// How a viewport command moves the viewport over time (Stage 3c V-3).
public struct NoteViewportAnimation: Sendable, Hashable {
    enum Curve: Sendable, Hashable {
        case linear
        case easeInOut
    }

    let curve: Curve
    /// Seconds.
    let duration: Double

    public static func linear(duration: Double = 0.3) -> NoteViewportAnimation {
        NoteViewportAnimation(curve: .linear, duration: duration)
    }

    public static func easeInOut(duration: Double = 0.35) -> NoteViewportAnimation {
        NoteViewportAnimation(curve: .easeInOut, duration: duration)
    }

    public static var `default`: NoteViewportAnimation { .easeInOut() }

    init(curve: Curve, duration: Double) {
        self.curve = curve
        self.duration = duration.isFinite ? max(duration, 0) : 0
    }

    /// Progress along the curve at elapsed time `t` (0 at the start, exactly 1 at the end).
    func progress(at t: Double) -> Double {
        guard duration > 0 else { return 1 }
        let x = min(max(t / duration, 0), 1)
        switch curve {
        case .linear: return x
        case .easeInOut: return x * x * (3 - 2 * x)
        }
    }

    /// The viewport at `progress` between two viewports. Zoom moves geometrically, so a
    /// zoom feels even; the offset follows the zoom so a fixed world point moves along a
    /// straight line on screen.
    static func interpolate(_ from: Viewport, _ to: Viewport, progress p: Double) -> Viewport {
        guard p < 1 else { return to }
        guard p > 0 else { return from }
        let zoom = from.zoom * pow(to.zoom / from.zoom, CGFloat(p))
        let offset = CGPoint(
            x: from.offset.x + (to.offset.x - from.offset.x) * CGFloat(p),
            y: from.offset.y + (to.offset.y - from.offset.y) * CGFloat(p)
        )
        return Viewport(offset: offset, zoom: zoom)
    }
}
