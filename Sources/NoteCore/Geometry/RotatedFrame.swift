import CoreGraphics

/// A frame rotated about its center (Stage 3b RT-1): the geometry every hit test,
/// containment and bounding box of a content uses.
struct RotatedFrame: Sendable, Equatable {
    /// The unrotated frame.
    let frame: CGRect
    /// Radians, clockwise on screen (y down), as SwiftUI's `rotationEffect`.
    let angle: CGFloat

    init(_ frame: CGRect, angle: CGFloat = 0) {
        self.frame = frame
        self.angle = angle.isFinite ? angle : 0
    }

    var isRotated: Bool { angle.truncatingRemainder(dividingBy: 2 * .pi) != 0 }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    /// A point of the unrotated frame carried by the rotation.
    func toWorld(_ point: CGPoint) -> CGPoint {
        guard isRotated else { return point }
        let c = center, dx = point.x - c.x, dy = point.y - c.y
        let cosA = cos(angle), sinA = sin(angle)
        return CGPoint(x: c.x + dx * cosA - dy * sinA, y: c.y + dx * sinA + dy * cosA)
    }

    /// A world point in the unrotated frame's space.
    func toLocal(_ point: CGPoint) -> CGPoint {
        guard isRotated else { return point }
        let c = center, dx = point.x - c.x, dy = point.y - c.y
        let cosA = cos(angle), sinA = sin(angle)
        return CGPoint(x: c.x + dx * cosA + dy * sinA, y: c.y - dx * sinA + dy * cosA)
    }

    /// A direction of the unrotated frame carried by the rotation.
    func rotate(_ vector: CGVector) -> CGVector {
        guard isRotated else { return vector }
        let cosA = cos(angle), sinA = sin(angle)
        return CGVector(dx: vector.dx * cosA - vector.dy * sinA, dy: vector.dx * sinA + vector.dy * cosA)
    }

    /// Top-leading, top-trailing, bottom-trailing, bottom-leading, rotated.
    var corners: [CGPoint] {
        [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
         CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)].map(toWorld)
    }

    /// The axis-aligned bounds of the rotated frame.
    var bounds: CGRect {
        guard isRotated else { return frame }
        let points = corners
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min() ?? frame.minX, minY = ys.min() ?? frame.minY
        return CGRect(x: minX, y: minY, width: (xs.max() ?? frame.maxX) - minX, height: (ys.max() ?? frame.maxY) - minY)
    }

    /// Whether a world point is inside the rotated frame (RT-3).
    func contains(_ point: CGPoint) -> Bool {
        frame.contains(toLocal(point))
    }

    /// Whether the rotated frame meets an axis-aligned world rectangle (RT-4): separating
    /// axis test over the rectangle's axes and the frame's.
    func intersects(_ rect: CGRect) -> Bool {
        guard isRotated else { return frame.intersects(rect) }
        guard bounds.intersects(rect) else { return false }
        let mine = corners
        let theirs = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                      CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let axes = [CGVector(dx: cos(angle), dy: sin(angle)), CGVector(dx: -sin(angle), dy: cos(angle))]
        for axis in axes {
            func project(_ points: [CGPoint]) -> (CGFloat, CGFloat) {
                let values = points.map { $0.x * axis.dx + $0.y * axis.dy }
                return (values.min() ?? 0, values.max() ?? 0)
            }
            let a = project(mine), b = project(theirs)
            if a.1 < b.0 || b.1 < a.0 { return false }
        }
        return true
    }

    /// The rotated outline, for drawing.
    var path: CGPath {
        let path = CGMutablePath()
        path.addLines(between: corners)
        path.closeSubpath()
        return path
    }
}
