import CoreGraphics
import SwiftUI

/// Paths of connectors in world space: where ends attach, the route between them, end
/// marks and the label position.
enum ConnectorGeometry {

    struct End: Equatable {
        var point: CGPoint
        /// Outward direction of the end's port, if it has one.
        var direction: CGVector?
    }

    /// An `openArrow` end mark: drawn by the renderer, whose length may depend on the
    /// zoom.
    struct OpenArrow: Sendable, Equatable {
        var tip: CGPoint
        /// Unit direction the route travels into the tip.
        var direction: CGVector
        /// The length of the route's segment ending at the tip.
        var reach: CGFloat
    }

    struct Shape {
        var line: Path
        var marks: Path
        var openArrows: [OpenArrow] = []
        var labelPoint: CGPoint
        /// Joint points, in route order.
        var joints: [CGPoint]
        /// On-route middle of each segment between consecutive points of the route
        /// (source end, joints, target end; for orthogonal routes the stubs leaving the
        /// ends): where a new joint is inserted (index = the joint index it gets).
        /// Inserting a joint there leaves the route unchanged.
        var segmentMiddles: [CGPoint]
    }

    static func controlDistance(_ distance: CGFloat, _ curvature: NoteConnectorStyle.Curvature = .standard) -> CGFloat {
        curvature.controlDistance(distance)
    }

    static func markSize(_ lineWidth: CGFloat) -> CGFloat {
        6 + lineWidth * 2
    }

    /// The ends of a connection between two frames. A named port resolves through
    /// `port`; no port, or an unknown one, attaches where the line toward the other
    /// end leaves the frame.
    static func ends(
        source: (frame: CGRect, port: String?),
        target: (frame: CGRect, port: String?),
        joints: [NoteJoint] = [],
        sourceAngle: CGFloat = 0,
        targetAngle: CGFloat = 0,
        port: (String, CGRect, Bool) -> (point: CGPoint, direction: CGVector?)?
    ) -> (End, End) {
        let fixedSource = source.port.flatMap { port($0, source.frame, true) }.map { End(point: $0.point, direction: $0.direction) }
        let fixedTarget = target.port.flatMap { port($0, target.frame, false) }.map { End(point: $0.point, direction: $0.direction) }
        // A free end aims at the nearest point of the route: its neighboring joint, or
        // the other end (J-1).
        let sourceAim = joints.first?.point ?? fixedTarget?.point ?? center(target.frame)
        let targetAim = joints.last?.point ?? fixedSource?.point ?? center(source.frame)
        return (
            fixedSource ?? border(of: RotatedFrame(source.frame, angle: sourceAngle), toward: sourceAim),
            fixedTarget ?? border(of: RotatedFrame(target.frame, angle: targetAngle), toward: targetAim)
        )
    }

    /// A port at `position` (points from the frame's top-left corner) of a frame rotated
    /// by `angle` about its center (Stage 3b RT-7): the port turns with the frame.
    static func portEnd(position: CGPoint, direction: NotePort.Direction?, frame: CGRect, angle: CGFloat) -> End {
        let placement = RotatedFrame(frame, angle: angle)
        return End(
            point: placement.toWorld(CGPoint(x: frame.minX + position.x, y: frame.minY + position.y)),
            direction: direction.map { placement.rotate($0.vector) }
        )
    }

    /// The border of a rotated frame toward `point` (Stage 3b RT-7): found in the frame's
    /// own axes and turned back.
    static func border(of placement: RotatedFrame, toward point: CGPoint) -> End {
        guard placement.isRotated else { return border(of: placement.frame, toward: point) }
        let local = border(of: placement.frame, toward: placement.toLocal(point))
        return End(point: placement.toWorld(local.point), direction: local.direction.map(placement.rotate))
    }

    /// Where the ray from the frame's center toward `point` leaves the frame, facing
    /// the side it leaves through.
    static func border(of frame: CGRect, toward point: CGPoint) -> End {
        let c = center(frame)
        let dx = point.x - c.x, dy = point.y - c.y
        guard dx != 0 || dy != 0 else { return End(point: c, direction: nil) }
        let tx = dx == 0 ? CGFloat.infinity : (frame.width / 2) / abs(dx)
        let ty = dy == 0 ? CGFloat.infinity : (frame.height / 2) / abs(dy)
        let t = min(tx, ty, 1)
        let hit = CGPoint(x: c.x + dx * t, y: c.y + dy * t)
        let direction = tx < ty ? CGVector(dx: dx > 0 ? 1 : -1, dy: 0) : CGVector(dx: 0, dy: dy > 0 ? 1 : -1)
        return End(point: hit, direction: direction)
    }

    /// The line, end marks, label position and edit points of a connector between two
    /// ends through `joints` (J-1).
    static func shape(from start: End, through joints: [NoteJoint] = [], to end: End, style: NoteConnectorStyle) -> Shape {
        let points = [start.point] + joints.map(\.point) + [end.point]
        let p0 = start.point, p1 = end.point
        let first = unit(CGVector(dx: points[1].x - p0.x, dy: points[1].y - p0.y)) ?? CGVector(dx: 1, dy: 0)
        let last = unit(CGVector(dx: p1.x - points[points.count - 2].x, dy: p1.y - points[points.count - 2].y)) ?? first
        let d0 = start.direction ?? first
        let d1 = end.direction ?? CGVector(dx: -last.dx, dy: -last.dy)
        var line = Path()
        var arrival = last
        var departure = CGVector(dx: -first.dx, dy: -first.dy)
        var middles: [CGPoint] = []
        // The length of the segment each middle belongs to (chords for curves), for
        // `LabelPlacement.longestSegment`.
        var lengths: [CGFloat] = []
        switch style.route {
        case .straight:
            addPolyline(points, cornerRadius: style.cornerRadius, to: &line)
            middles = zip(points, points.dropFirst()).map { CGPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
            lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        case .curved:
            line.move(to: p0)
            for index in 0..<(points.count - 1) {
                let a = points[index], b = points[index + 1]
                let k = controlDistance(hypot(b.x - a.x, b.y - a.y), style.curvature)
                let c0 = index == 0
                    ? CGPoint(x: a.x + d0.dx * k, y: a.y + d0.dy * k)
                    : control(joints[index - 1], outgoing: true, previous: points[index - 1], next: b)
                let c1 = index + 1 == points.count - 1
                    ? CGPoint(x: b.x + d1.dx * k, y: b.y + d1.dy * k)
                    : control(joints[index], outgoing: false, previous: a, next: points[index + 2])
                line.addCurve(to: b, control1: c0, control2: c1)
                middles.append(cubic(a, c0, c1, b, 0.5))
                lengths.append(hypot(b.x - a.x, b.y - a.y))
                if index == 0 {
                    departure = unit(CGVector(dx: a.x - c0.x, dy: a.y - c0.y)) ?? departure
                }
                if index + 1 == points.count - 1 {
                    arrival = unit(CGVector(dx: b.x - c1.x, dy: b.y - c1.y)) ?? arrival
                }
            }
        case .orthogonal:
            let stub: CGFloat = 16
            let s0 = CGPoint(x: p0.x + d0.dx * stub, y: p0.y + d0.dy * stub)
            let s1 = CGPoint(x: p1.x + d1.dx * stub, y: p1.y + d1.dy * stub)
            var horizontal = abs(d0.dx) >= abs(d0.dy)
            var polyline = [p0, s0]
            let inner = [s0] + joints.map(\.point) + [s1]
            if joints.isEmpty {
                let c0 = horizontal ? CGPoint(x: (s0.x + s1.x) / 2, y: s0.y) : CGPoint(x: s0.x, y: (s0.y + s1.y) / 2)
                let c1 = horizontal ? CGPoint(x: (s0.x + s1.x) / 2, y: s1.y) : CGPoint(x: s1.x, y: (s0.y + s1.y) / 2)
                polyline += [c0, c1, s1]
                middles = [CGPoint(x: (c0.x + c1.x) / 2, y: (c0.y + c1.y) / 2)]
                lengths = [hypot(c1.x - c0.x, c1.y - c0.y)]
            } else {
                // Direction the route arrives at each point in: it leaves the start along
                // its port.
                var incoming = d0
                for (a, b) in zip(inner, inner.dropFirst()) {
                    // The route runs straight through a joint (the next segment starts
                    // along the arriving leg's axis), so a joint inserted on a leg leaves
                    // the route as it was, unless that first leg would run back over the
                    // arriving one: then it turns first.
                    horizontal = abs(incoming.dx) >= abs(incoming.dy)
                    let first = horizontal ? CGVector(dx: b.x - a.x, dy: 0) : CGVector(dx: 0, dy: b.y - a.y)
                    if first.dx * incoming.dx + first.dy * incoming.dy < 0 { horizontal.toggle() }
                    let corner = horizontal ? CGPoint(x: b.x, y: a.y) : CGPoint(x: a.x, y: b.y)
                    if corner != a && corner != b { polyline.append(corner) }
                    polyline.append(b)
                    middles.append(midpoint(a, corner, b))
                    lengths.append(hypot(corner.x - a.x, corner.y - a.y) + hypot(b.x - corner.x, b.y - corner.y))
                    let lastStart = corner != b ? corner : a
                    if let arriving = unit(CGVector(dx: b.x - lastStart.x, dy: b.y - lastStart.y)) {
                        incoming = arriving
                    }
                }
            }
            polyline.append(p1)
            addPolyline(polyline, cornerRadius: style.cornerRadius, to: &line)
            arrival = CGVector(dx: -d1.dx, dy: -d1.dy)
            departure = CGVector(dx: -d0.dx, dy: -d0.dy)
        }
        var marks = Path()
        let size = markSize(style.lineWidth)
        addMark(style.targetMark, at: p1, travelling: arrival, size: size, to: &marks)
        addMark(style.sourceMark, at: p0, travelling: departure, size: size, to: &marks)
        let label: CGPoint
        if middles.isEmpty {
            label = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
        } else {
            switch style.labelPlacement {
            case .middleSegment:
                label = middles[middles.count / 2]
            case .longestSegment:
                // The first of equally long segments.
                let longest = lengths.indices.max { lengths[$0] < lengths[$1] || (lengths[$0] == lengths[$1] && $0 > $1) } ?? 0
                label = middles[longest]
            }
        }
        var openArrows: [OpenArrow] = []
        if style.targetMark == .openArrow {
            let previous = points[points.count - 2]
            openArrows.append(OpenArrow(tip: p1, direction: arrival, reach: hypot(p1.x - previous.x, p1.y - previous.y)))
        }
        if style.sourceMark == .openArrow {
            openArrows.append(OpenArrow(tip: p0, direction: departure, reach: hypot(points[1].x - p0.x, points[1].y - p0.y)))
        }
        return Shape(
            line: line, marks: marks, openArrows: openArrows, labelPoint: label, joints: joints.map(\.point), segmentMiddles: middles
        )
    }

    /// Adds a polyline from its first point, skipping repeated points, with each corner
    /// rounded by an arc of `cornerRadius` limited to half of its shorter segment.
    private static func addPolyline(_ points: [CGPoint], cornerRadius: CGFloat, to path: inout Path) {
        var unique: [CGPoint] = []
        for point in points where unique.last != point { unique.append(point) }
        guard let first = unique.first else { return }
        path.move(to: first)
        guard unique.count > 1 else { return }
        if cornerRadius > 0 {
            for index in 1..<(unique.count - 1) {
                let a = unique[index - 1], corner = unique[index], b = unique[index + 1]
                guard let incoming = unit(CGVector(dx: corner.x - a.x, dy: corner.y - a.y)),
                      let outgoing = unit(CGVector(dx: b.x - corner.x, dy: b.y - corner.y)) else {
                    path.addLine(to: corner)
                    continue
                }
                let turn = acos(max(-1, min(1, incoming.dx * outgoing.dx + incoming.dy * outgoing.dy)))
                // Straight on, or turning back on itself: no arc fits.
                guard turn > 0.001, turn < .pi - 0.001 else {
                    path.addLine(to: corner)
                    continue
                }
                let tangentFactor = tan(turn / 2)
                let limit = min(hypot(corner.x - a.x, corner.y - a.y), hypot(b.x - corner.x, b.y - corner.y)) / 2
                let radius = min(cornerRadius * tangentFactor, limit) / tangentFactor
                path.addArc(tangent1End: corner, tangent2End: b, radius: radius)
            }
        } else {
            for point in unique.dropFirst().dropLast() { path.addLine(to: point) }
        }
        path.addLine(to: unique[unique.count - 1])
    }

    /// The point halfway along the two legs a → corner → b.
    private static func midpoint(_ a: CGPoint, _ corner: CGPoint, _ b: CGPoint) -> CGPoint {
        let first = hypot(corner.x - a.x, corner.y - a.y)
        let second = hypot(b.x - corner.x, b.y - corner.y)
        let half = (first + second) / 2
        if half <= first, first > 0 {
            let t = half / first
            return CGPoint(x: a.x + (corner.x - a.x) * t, y: a.y + (corner.y - a.y) * t)
        }
        guard second > 0 else { return corner }
        let t = (half - first) / second
        return CGPoint(x: corner.x + (b.x - corner.x) * t, y: corner.y + (b.y - corner.y) * t)
    }

    /// The control of a joint on one side: its explicit offset, or a smooth tangent
    /// through its neighbors (Catmull-Rom).
    private static func control(_ joint: NoteJoint, outgoing: Bool, previous: CGPoint, next: CGPoint) -> CGPoint {
        if let offset = outgoing ? joint.outgoing : joint.incoming {
            return CGPoint(x: joint.point.x + offset.dx, y: joint.point.y + offset.dy)
        }
        let tangent = CGVector(dx: (next.x - previous.x) / 6, dy: (next.y - previous.y) / 6)
        return outgoing
            ? CGPoint(x: joint.point.x + tangent.dx, y: joint.point.y + tangent.dy)
            : CGPoint(x: joint.point.x - tangent.dx, y: joint.point.y - tangent.dy)
    }

    private static func cubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let x = u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x
        let y = u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y
        return CGPoint(x: x, y: y)
    }

    private static func addMark(_ mark: NoteConnectorStyle.EndMark, at tip: CGPoint, travelling direction: CGVector, size: CGFloat, to path: inout Path) {
        switch mark {
        case .none:
            return
        case .arrow:
            let back = CGPoint(x: tip.x - direction.dx * size, y: tip.y - direction.dy * size)
            let half = size * 0.45
            let normal = CGVector(dx: -direction.dy, dy: direction.dx)
            path.move(to: tip)
            path.addLine(to: CGPoint(x: back.x + normal.dx * half, y: back.y + normal.dy * half))
            path.addLine(to: CGPoint(x: back.x - normal.dx * half, y: back.y - normal.dy * half))
            path.closeSubpath()
        case .dot:
            let radius = size * 0.35
            path.addEllipse(in: CGRect(x: tip.x - radius, y: tip.y - radius, width: radius * 2, height: radius * 2))
        case .openArrow:
            // Drawn by the renderer (`openArrowPath`).
            return
        }
    }

    /// The two strokes of an open arrow `length` long, at most its segment's length.
    static func openArrowPath(_ arrow: OpenArrow, length: CGFloat) -> Path {
        let back = min(length, arrow.reach)
        guard back > 0, back.isFinite else { return Path() }
        let wing = back * 0.55
        let base = CGPoint(x: arrow.tip.x - arrow.direction.dx * back, y: arrow.tip.y - arrow.direction.dy * back)
        var path = Path()
        path.move(to: CGPoint(x: base.x - arrow.direction.dy * wing, y: base.y + arrow.direction.dx * wing))
        path.addLine(to: arrow.tip)
        path.addLine(to: CGPoint(x: base.x + arrow.direction.dy * wing, y: base.y - arrow.direction.dx * wing))
        return path
    }

    static func center(_ frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    static func unit(_ vector: CGVector) -> CGVector? {
        let length = hypot(vector.dx, vector.dy)
        guard length > 0, length.isFinite else { return nil }
        return CGVector(dx: vector.dx / length, dy: vector.dy / length)
    }
}
