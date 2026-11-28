import CoreGraphics
import SwiftUI

/// The filled region of a stroke (I-R-8): each sample offset by half its width along
/// the stroke's normal, both sides smoothed through segment midpoints and joined with
/// round ends. A pen's width follows the force (a fixed curve when force is absent); a
/// marker's width is constant. Filled once (non-zero winding), so a translucent marker
/// does not darken where it crosses itself.
enum InkOutline {

    /// Fraction of the width at zero force; full width at full force.
    static let minimumForceWidth = 0.35
    /// Width fraction used when the input has no force (a finger).
    static let unforcedWidth = 0.75

    static func path(for stroke: InkStroke) -> Path {
        path(samples: stroke.samples, kind: stroke.kind, width: stroke.width)
    }

    static func path(samples: [InkSample], kind: InkKind, width: Double) -> Path {
        var path = Path()
        guard let first = samples.first, width > 0 else { return path }
        let points = samples.map(\.location)
        let halves = samples.map { halfWidth($0, kind: kind, width: width) }
        // A tap, or samples that never moved: a dot.
        if points.allSatisfy({ $0 == first.location }) {
            let r = halves.max() ?? 0
            path.addEllipse(in: CGRect(x: first.location.x - r, y: first.location.y - r, width: r * 2, height: r * 2))
            return path
        }
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        left.reserveCapacity(points.count)
        right.reserveCapacity(points.count)
        for index in points.indices {
            var normal = CGVector(dx: 0, dy: 0)
            // The direction through the neighbors; repeated points borrow the nearest
            // direction that exists.
            var back = index, ahead = index
            while normal == CGVector(dx: 0, dy: 0) {
                let previous = points[max(back - 1, 0)], next = points[min(ahead + 1, points.count - 1)]
                let dx = next.x - previous.x, dy = next.y - previous.y
                let length = (dx * dx + dy * dy).squareRoot()
                if length > 0 {
                    normal = CGVector(dx: -dy / length, dy: dx / length)
                } else {
                    back = max(back - 1, 0)
                    ahead = min(ahead + 1, points.count - 1)
                    if back == 0, ahead == points.count - 1 { normal = CGVector(dx: 0, dy: 1) }
                }
            }
            let p = points[index], h = halves[index]
            left.append(CGPoint(x: p.x + normal.dx * h, y: p.y + normal.dy * h))
            right.append(CGPoint(x: p.x - normal.dx * h, y: p.y - normal.dy * h))
        }
        smooth(left, startsSubpath: true, into: &path)
        cap(center: points[points.count - 1], from: left[left.count - 1], to: right[right.count - 1],
            radius: halves[halves.count - 1], outward: direction(points, atEnd: true), into: &path)
        smooth(right.reversed(), startsSubpath: false, into: &path)
        cap(center: points[0], from: right[0], to: left[0], radius: halves[0], outward: direction(points, atEnd: false), into: &path)
        path.closeSubpath()
        return path
    }

    static func halfWidth(_ sample: InkSample, kind: InkKind, width: Double) -> CGFloat {
        switch kind {
        case .marker:
            return CGFloat(width / 2)
        case .pen:
            let fraction = sample.force.map { minimumForceWidth + (1 - minimumForceWidth) * $0 } ?? unforcedWidth
            return CGFloat(width * fraction / 2)
        }
    }

    /// The widest half width a stroke can have, for conservative bounds.
    static func maximumHalfWidth(kind: InkKind, width: Double) -> CGFloat {
        CGFloat(width / 2)
    }

    /// World bounds of a stroke's region.
    static func bounds(of stroke: InkStroke) -> CGRect {
        guard let first = stroke.samples.first else { return .null }
        var minX = first.location.x, maxX = first.location.x, minY = first.location.y, maxY = first.location.y
        for sample in stroke.samples {
            minX = min(minX, sample.location.x); maxX = max(maxX, sample.location.x)
            minY = min(minY, sample.location.y); maxY = max(maxY, sample.location.y)
        }
        let h = maximumHalfWidth(kind: stroke.kind, width: stroke.width) + 1
        return CGRect(x: minX - h, y: minY - h, width: maxX - minX + h * 2, height: maxY - minY + h * 2)
    }

    private static func smooth(_ points: some Collection<CGPoint>, startsSubpath: Bool, into path: inout Path) {
        let points = Array(points)
        if startsSubpath { path.move(to: points[0]) } else { path.addLine(to: points[0]) }
        guard points.count > 2 else {
            path.addLine(to: points[points.count - 1])
            return
        }
        for index in 1..<(points.count - 1) {
            let mid = CGPoint(x: (points[index].x + points[index + 1].x) / 2, y: (points[index].y + points[index + 1].y) / 2)
            path.addQuadCurve(to: mid, control: points[index])
        }
        path.addLine(to: points[points.count - 1])
    }

    /// A round end from one side to the other around `center`, through the tip that
    /// lies `radius` ahead in `outward`.
    private static func cap(center: CGPoint, from: CGPoint, to: CGPoint, radius: CGFloat, outward: CGVector, into path: inout Path) {
        guard radius > 0 else {
            path.addLine(to: to)
            return
        }
        let tip = CGPoint(x: center.x + outward.dx * radius, y: center.y + outward.dy * radius)
        quarter(center: center, radius: radius, from: from, to: tip, into: &path)
        quarter(center: center, radius: radius, from: tip, to: to, into: &path)
    }

    /// The shorter arc between two points on a circle; an increasing angle is
    /// `clockwise: false` in Core Graphics' terms, in any orientation of the axes.
    private static func quarter(center: CGPoint, radius: CGFloat, from: CGPoint, to: CGPoint, into path: inout Path) {
        let a0 = atan2(from.y - center.y, from.x - center.x)
        let a1 = atan2(to.y - center.y, to.x - center.x)
        var delta = a1 - a0
        while delta > .pi { delta -= 2 * .pi }
        while delta <= -.pi { delta += 2 * .pi }
        path.addArc(center: center, radius: radius, startAngle: .radians(a0), endAngle: .radians(a0 + delta), clockwise: delta < 0)
    }

    /// Unit direction from the last distinct point before `index` toward it (or the
    /// first distinct point after it, reversed, at the start).
    private static func direction(_ points: [CGPoint], atEnd: Bool) -> CGVector {
        let anchor = atEnd ? points[points.count - 1] : points[0]
        let others = atEnd ? Array(points.dropLast().reversed()) : Array(points.dropFirst())
        for other in others where other != anchor {
            let dx = anchor.x - other.x, dy = anchor.y - other.y
            let length = (dx * dx + dy * dy).squareRoot()
            return CGVector(dx: dx / length, dy: dy / length)
        }
        return CGVector(dx: 1, dy: 0)
    }
}
