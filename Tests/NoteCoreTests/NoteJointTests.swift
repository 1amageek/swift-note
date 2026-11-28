import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// Connector paths through joints and the joint interactions (Stage 2i).
@Suite("Connector joints")
@MainActor
struct NoteJointTests {

    static func points(_ path: Path) -> [CGPoint] {
        var result: [CGPoint] = []
        path.forEach { element in
            switch element {
            case .move(let p), .line(let p): result.append(p)
            case .curve(let p, _, _): result.append(p)
            case .quadCurve(let p, _): result.append(p)
            case .closeSubpath: break
            }
        }
        return result
    }

    let start = ConnectorGeometry.End(point: CGPoint(x: 0, y: 0), direction: CGVector(dx: 1, dy: 0))
    let end = ConnectorGeometry.End(point: CGPoint(x: 300, y: 0), direction: CGVector(dx: -1, dy: 0))
    let joints = [NoteJoint(CGPoint(x: 100, y: 100)), NoteJoint(CGPoint(x: 200, y: -50))]

    @Test("Straight and curved routes pass through every joint in order (J-1)", .timeLimit(.minutes(1)))
    func throughJoints() {
        for route in [NoteConnectorStyle.Route.straight, .curved] {
            let shape = ConnectorGeometry.shape(from: start, through: joints, to: end, style: NoteConnectorStyle(route: route, targetMark: .none))
            #expect(Self.points(shape.line) == [start.point, joints[0].point, joints[1].point, end.point], "\(route)")
            #expect(shape.joints == joints.map(\.point))
            #expect(shape.segmentMiddles.count == 3)
        }
        let straight = ConnectorGeometry.shape(from: start, through: joints, to: end, style: NoteConnectorStyle(route: .straight))
        #expect(straight.segmentMiddles == [CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 25), CGPoint(x: 250, y: -25)])
        #expect(straight.labelPoint == CGPoint(x: 150, y: 25))
    }

    @Test("Curved routes use a joint's explicit controls", .timeLimit(.minutes(1)))
    func explicitControls() {
        let joint = NoteJoint(CGPoint(x: 150, y: 80), incoming: CGVector(dx: -40, dy: 0), outgoing: CGVector(dx: 0, dy: 60))
        let shape = ConnectorGeometry.shape(from: start, through: [joint], to: end, style: NoteConnectorStyle(route: .curved, targetMark: .none))
        var controls: [CGPoint] = []
        shape.line.forEach { element in
            if case .curve(_, let c1, let c2) = element { controls += [c1, c2] }
        }
        #expect(controls[1] == CGPoint(x: 110, y: 80), "incoming control")
        #expect(controls[2] == CGPoint(x: 150, y: 140), "outgoing control")
    }

    @Test("Orthogonal routes through joints keep right angles and visit the joints", .timeLimit(.minutes(1)))
    func orthogonal() {
        let shape = ConnectorGeometry.shape(from: start, through: joints, to: end, style: NoteConnectorStyle(route: .orthogonal, targetMark: .none))
        let points = Self.points(shape.line)
        for (a, b) in zip(points, points.dropFirst()) {
            #expect(a.x == b.x || a.y == b.y, "\(a) -> \(b)")
        }
        for joint in joints { #expect(points.contains(joint.point)) }
        #expect(shape.segmentMiddles.count == 3)
    }

    @Test("A free end aims at its nearest joint; bounds cover joints and controls; reversing swaps controls", .timeLimit(.minutes(1)))
    func endsAndBounds() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let (a, _) = ConnectorGeometry.ends(
            source: (frame, nil), target: (CGRect(x: 500, y: 0, width: 100, height: 100), nil),
            joints: [NoteJoint(CGPoint(x: 50, y: 400))]
        ) { _, _, _ in nil }
        #expect(a.point == CGPoint(x: 50, y: 100), "leaves through the bottom toward the joint, not the side toward the target")
        let bounds = ConnectorIndex<String>.bounds(frame, frame, joints: [NoteJoint(CGPoint(x: 900, y: 0), outgoing: CGVector(dx: 0, dy: 700))], style: NoteConnectorStyle())
        #expect(bounds.contains(CGPoint(x: 900, y: 700)))
        let connection = NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"), joints: [
            NoteJoint(CGPoint(x: 1, y: 1), incoming: CGVector(dx: -1, dy: 0), outgoing: CGVector(dx: 1, dy: 0)), NoteJoint(CGPoint(x: 2, y: 2)),
        ])
        #expect(connection.reversed.joints == [NoteJoint(CGPoint(x: 2, y: 2)), NoteJoint(CGPoint(x: 1, y: 1), incoming: CGVector(dx: 1, dy: 0), outgoing: CGVector(dx: -1, dy: 0))])
        #expect(connection.reversed.reversed == connection)
    }

    // MARK: - Machine

    typealias Machine = InteractionMachine<String>
    let route = [NoteJoint(CGPoint(x: 10, y: 10)), NoteJoint(CGPoint(x: 20, y: 20))]

    @Test("Dragging a joint emits one reroute; an unmoved press emits none; a press ends editing (J-3)", .timeLimit(.minutes(1)))
    func dragJoint() {
        var machine = Machine()
        #expect(machine.pressJoint("k", index: 1, insert: false, at: CGPoint(x: 20, y: 20), joints: route, editing: "e")
                == [.setEditing(nil), .event(.began(.reroute("k")))])
        machine.move(to: CGPoint(x: 25, y: 30), contents: { _ in [] })
        #expect(machine.jointOverrides["k"] == [route[0], NoteJoint(CGPoint(x: 25, y: 30))])
        #expect(machine.release(selection: ["k"], isPresent: { _ in true }) == [
            .edit(.reroute(NoteRouteChange(id: "k", before: route, after: [route[0], NoteJoint(CGPoint(x: 25, y: 30))]))),
            .event(.ended(.reroute("k"), committed: true)),
        ])
        _ = machine.pressJoint("k", index: 0, insert: false, at: .zero, joints: route, editing: nil)
        #expect(machine.isUnmovedDrag)
        #expect(machine.release(selection: ["k"], isPresent: { _ in true }) == [.event(.ended(.reroute("k"), committed: true))])
        #expect(machine.pressJoint("k", index: 2, insert: false, at: .zero, joints: route, editing: nil).isEmpty, "no such joint")
    }

    @Test("Inserting a joint, and removing one, each emit one reroute", .timeLimit(.minutes(1)))
    func insertAndRemove() {
        var machine = Machine()
        _ = machine.pressJoint("k", index: 1, insert: true, at: CGPoint(x: 15, y: 15), joints: route, editing: nil)
        machine.move(to: CGPoint(x: 15, y: 40), contents: { _ in [] })
        #expect(machine.release(selection: ["k"], isPresent: { _ in true }).first
                == .edit(.reroute(NoteRouteChange(id: "k", before: route, after: [route[0], NoteJoint(CGPoint(x: 15, y: 40)), route[1]]))))
        #expect(machine.removeJoint("k", index: 0, joints: route) == [.edit(.reroute(NoteRouteChange(id: "k", before: route, after: [route[1]])))])
        #expect(machine.removeJoint("k", index: 5, joints: route).isEmpty)
    }

    @Test("Pressing an insert handle without moving inserts nothing (J-3)", .timeLimit(.minutes(1)))
    func insertWithoutMoving() {
        var machine = Machine()
        _ = machine.pressJoint("k", index: 1, insert: true, at: CGPoint(x: 15, y: 15), joints: route, editing: nil)
        #expect(machine.isUnmovedDrag)
        #expect(machine.release(selection: ["k"], isPresent: { _ in true }) == [.event(.ended(.reroute("k"), committed: true))], "a click, no edit")
    }

    @Test("Releasing a joint drag of a connector that is gone emits no edit and is not committed (J-4)", .timeLimit(.minutes(1)))
    func releaseGoneConnector() {
        var machine = Machine()
        _ = machine.pressJoint("k", index: 0, insert: false, at: .zero, joints: route, editing: nil)
        machine.move(to: CGPoint(x: 5, y: 5), contents: { _ in [] })
        #expect(machine.release(selection: ["k"], isPresent: { _ in false }) == [.event(.ended(.reroute("k"), committed: false))])
    }

    @Test("A content leaving a drag by being edited keeps the routes between the others (J-5)", .timeLimit(.minutes(1)))
    func editingKeepsRoutes() {
        var machine = Machine()
        let frames: [String: CGRect] = [
            "a": CGRect(x: 0, y: 0, width: 10, height: 10), "b": CGRect(x: 50, y: 0, width: 10, height: 10), "c": CGRect(x: 0, y: 50, width: 10, height: 10),
        ]
        _ = machine.pressContent(
            "a", additive: false, at: .zero, selection: ["a", "b", "c"], editing: nil,
            framesInDataOrder: { ids in ids.sorted().compactMap { id in frames[id].map { (id, $0) } } },
            routesBetween: { _ in [.init(id: "k", ends: ["a", "b"], joints: route), .init(id: "m", ends: ["a", "c"], joints: route)] }
        )
        machine.move(to: CGPoint(x: 5, y: 7), contents: { _ in [] })
        _ = machine.editingChanged(to: "c")
        let moved = route.map { $0.translated(by: CGSize(width: 5, height: 7)) }
        #expect(machine.jointOverrides == ["k": moved], "ab still follows; ac lost an end")
        guard case .edit(.move(_, let routes, _)) = machine.release(selection: ["a", "b"], isPresent: { _ in true }).first else {
            Issue.record("expected a move")
            return
        }
        #expect(routes == [NoteRouteChange(id: "k", before: route, after: moved)])
    }

    @Test("Inserting at an orthogonal insert handle keeps the route; insert handles sit on the route", .timeLimit(.minutes(1)))
    func orthogonalInsertKeepsRoute() {
        let style = NoteConnectorStyle(route: .orthogonal, targetMark: .none)
        for base in [[NoteJoint](), joints] {
            let shape = ConnectorGeometry.shape(from: start, through: base, to: end, style: style)
            let before = Self.corners(Self.points(shape.line))
            for (index, middle) in shape.segmentMiddles.enumerated() {
                #expect(Self.lies(middle, on: Self.points(shape.line)), "insert handle \(index) is on the route")
                var inserted = base
                inserted.insert(NoteJoint(middle), at: index)
                let after = ConnectorGeometry.shape(from: start, through: inserted, to: end, style: style)
                #expect(Self.corners(Self.points(after.line)) == before, "inserting at handle \(index) of \(base.count) joints")
            }
        }
    }

    @Test("An orthogonal route never runs back over itself at a joint", .timeLimit(.minutes(1)))
    func orthogonalNoReversal() {
        let style = NoteConnectorStyle(route: .orthogonal, targetMark: .none)
        let up = ConnectorGeometry.End(point: CGPoint(x: 0, y: 0), direction: CGVector(dx: 0, dy: -1))
        let right = ConnectorGeometry.End(point: CGPoint(x: 0, y: 0), direction: CGVector(dx: 1, dy: 0))
        let target = ConnectorGeometry.End(point: CGPoint(x: 300, y: 50), direction: CGVector(dx: -1, dy: 0))
        let cases: [(ConnectorGeometry.End, [NoteJoint])] = [
            (up, [NoteJoint(CGPoint(x: 0, y: -100))]),           // a joint straight above the start, the end below it
            (right, [NoteJoint(CGPoint(x: -80, y: 40))]),        // a joint behind the start, off its line
            (up, [NoteJoint(CGPoint(x: 0, y: -100)), NoteJoint(CGPoint(x: 60, y: -40))]),
            // (A joint exactly on the line behind the arriving leg cannot be reached
            // without turning back; no case here.)
        ]
        for (start, joints) in cases {
            let shape = ConnectorGeometry.shape(from: start, through: joints, to: target, style: style)
            var points: [CGPoint] = []
            for point in Self.points(shape.line) where points.last != point { points.append(point) }
            // Every leg from the start's stub to the end's stub.
            for index in 0..<(points.count - 3) {
                let a = points[index], b = points[index + 1], c = points[index + 2]
                let dot = (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y)
                #expect(dot >= 0, "\(a) -> \(b) -> \(c) turns back (joints \(joints.map(\.point)))")
            }
            for joint in joints { #expect(points.contains(joint.point)) }
        }
    }

    @Test("Indexed bounds contain the drawn route, also for curves through joints", .timeLimit(.minutes(1)))
    func boundsContainRoute() {
        let a = CGRect(x: 0, y: 0, width: 100, height: 100), b = CGRect(x: 200, y: 0, width: 100, height: 100)
        let cases: [([NoteJoint], String?, String?)] = [
            ([NoteJoint(CGPoint(x: 150, y: 3_000))], NotePort.top, NotePort.top),
            ([NoteJoint(CGPoint(x: -800, y: 50)), NoteJoint(CGPoint(x: 900, y: -700))], nil, NotePort.bottom),
            ([], NotePort.top, NotePort.top),
        ]
        let registry = PortRegistry<String>()
        for (joints, sourcePort, targetPort) in cases {
            for route in [NoteConnectorStyle.Route.curved, .straight, .orthogonal] {
                let style = NoteConnectorStyle(route: route, cornerRadius: 12)
                let (s, e) = ConnectorGeometry.ends(source: (a, sourcePort), target: (b, targetPort), joints: joints) { name, frame, _ in
                    registry.resolve("x", port: name, frame: frame)
                }
                let shape = ConnectorGeometry.shape(from: s, through: joints, to: e, style: style)
                let drawn = shape.line.boundingRect.union(shape.marks.boundingRect)
                let bounds = ConnectorIndex<String>.bounds(a, b, joints: joints, style: style)
                #expect(bounds.contains(drawn), "\(route) through \(joints.count) joints: \(drawn) in \(bounds)")
            }
        }
    }

    @Test("A corner radius rounds every corner of straight and orthogonal routes, limited by its segments", .timeLimit(.minutes(1)))
    func cornerRadius() {
        let s = ConnectorGeometry.End(point: CGPoint(x: 0, y: 0), direction: CGVector(dx: 1, dy: 0))
        let e = ConnectorGeometry.End(point: CGPoint(x: 300, y: 100), direction: CGVector(dx: -1, dy: 0))
        // Joints whose orthogonal route never runs back over itself, so no corner lies on
        // another leg.
        let turning = [NoteJoint(CGPoint(x: 100, y: 60)), NoteJoint(CGPoint(x: 200, y: 160))]
        for (route, through) in [(NoteConnectorStyle.Route.orthogonal, [NoteJoint]()), (.orthogonal, turning), (.straight, joints)] {
            let sharp = ConnectorGeometry.shape(from: s, through: through, to: e, style: NoteConnectorStyle(route: route, targetMark: .none))
            let round = ConnectorGeometry.shape(from: s, through: through, to: e, style: NoteConnectorStyle(route: route, cornerRadius: 6, targetMark: .none))
            let corners = Self.corners(Self.points(sharp.line)).dropFirst().dropLast()
            #expect(!corners.isEmpty)
            let sharpStroke = sharp.line.strokedPath(StrokeStyle(lineWidth: 1))
            let roundStroke = round.line.strokedPath(StrokeStyle(lineWidth: 1))
            for corner in corners {
                #expect(sharpStroke.contains(corner), "\(route): a zero radius keeps the corner \(corner)")
                #expect(!roundStroke.contains(corner), "\(route): the corner \(corner) is cut by the arc")
            }
            var arcs = 0
            round.line.forEach { if case .curve = $0 { arcs += 1 } }
            #expect(arcs >= corners.count, "\(route): one arc (or more curve pieces) per corner")
            #expect(round.segmentMiddles == sharp.segmentMiddles, "insert handles do not move")
        }
        // A radius larger than half a segment is limited, so neighboring arcs never overlap:
        // the route still reaches both ends and every joint's neighborhood.
        let huge = ConnectorGeometry.shape(from: s, through: joints, to: e, style: NoteConnectorStyle(route: .straight, cornerRadius: 10_000, targetMark: .none))
        let stroke = huge.line.strokedPath(StrokeStyle(lineWidth: 1, lineCap: .round))
        #expect(stroke.contains(s.point) && stroke.contains(e.point))
        let sharpBounds = ConnectorGeometry.shape(from: s, through: joints, to: e, style: NoteConnectorStyle(route: .straight, targetMark: .none)).line.boundingRect
        #expect(sharpBounds.insetBy(dx: -0.5, dy: -0.5).contains(huge.line.boundingRect), "arcs stay inside their corners")
    }

    /// Points where the route turns, without repeats or points along a straight run.
    static func corners(_ points: [CGPoint]) -> [CGPoint] {
        var unique: [CGPoint] = []
        for point in points where unique.last != point { unique.append(point) }
        guard unique.count > 2 else { return unique }
        var result = [unique[0]]
        for index in 1..<(unique.count - 1) {
            let a = unique[index - 1], p = unique[index], b = unique[index + 1]
            let cross = (p.x - a.x) * (b.y - p.y) - (p.y - a.y) * (b.x - p.x)
            if abs(cross) > 0.0001 { result.append(p) }
        }
        result.append(unique[unique.count - 1])
        return result
    }

    static func lies(_ point: CGPoint, on polyline: [CGPoint]) -> Bool {
        zip(polyline, polyline.dropFirst()).contains { a, b in
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0 else { return hypot(point.x - a.x, point.y - a.y) < 0.01 }
            let cross = abs((b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)) / length
            let dot = ((point.x - a.x) * (b.x - a.x) + (point.y - a.y) * (b.y - a.y)) / (length * length)
            return cross < 0.01 && dot >= -0.0001 && dot <= 1.0001
        }
    }

    @Test("The connector disappearing or its joints changing cancels a joint drag silently (J-4)", .timeLimit(.minutes(1)))
    func cancelled() {
        var machine = Machine()
        _ = machine.pressJoint("k", index: 0, insert: false, at: .zero, joints: route, editing: nil)
        #expect(machine.appDataChanged(frame: { _ in .zero }, joints: { _ in route }).isEmpty, "unchanged joints keep the drag")
        #expect(machine.isActive)
        #expect(machine.appDataChanged(frame: { _ in .zero }, joints: { _ in [] }) == [.event(.ended(.reroute("k"), committed: false))])
        _ = machine.pressJoint("k", index: 0, insert: false, at: .zero, joints: route, editing: nil)
        #expect(machine.appDataChanged(frame: { _ in .zero }, joints: { _ in nil }) == [.event(.ended(.reroute("k"), committed: false))])
    }

    @Test("Dragging both ends moves the connector's joints in the same move edit (J-5)", .timeLimit(.minutes(1)))
    func routesFollow() {
        var machine = Machine()
        let frames: [String: CGRect] = ["a": CGRect(x: 0, y: 0, width: 10, height: 10), "b": CGRect(x: 50, y: 0, width: 10, height: 10)]
        _ = machine.pressContent(
            "a", additive: false, at: .zero, selection: ["a", "b"], editing: nil,
            framesInDataOrder: { ids in ids.sorted().compactMap { id in frames[id].map { (id, $0) } } },
            routesBetween: { _ in [.init(id: "k", ends: ["a", "b"], joints: route)] }
        )
        machine.move(to: CGPoint(x: 5, y: 7), contents: { _ in [] })
        let moved = route.map { $0.translated(by: CGSize(width: 5, height: 7)) }
        #expect(machine.jointOverrides == ["k": moved])
        guard case .edit(.move(let changes, let routes, _)) = machine.release(selection: ["a", "b"], isPresent: { _ in true }).first else {
            Issue.record("expected a move")
            return
        }
        #expect(changes.count == 2)
        #expect(routes == [NoteRouteChange(id: "k", before: route, after: moved)])

        // One end leaving the drag stops the route from following.
        _ = machine.pressContent(
            "a", additive: false, at: .zero, selection: ["a", "b"], editing: nil,
            framesInDataOrder: { ids in ids.sorted().compactMap { id in frames[id].map { (id, $0) } } },
            routesBetween: { _ in [.init(id: "k", ends: ["a", "b"], joints: route)] }
        )
        _ = machine.appDataChanged(frame: { $0 == "b" ? CGRect(x: 99, y: 0, width: 10, height: 10) : frames[$0] }, joints: { _ in route })
        machine.move(to: CGPoint(x: 5, y: 7), contents: { _ in [] })
        guard case .edit(.move(_, let kept, _)) = machine.release(selection: ["a"], isPresent: { _ in true }).first else {
            Issue.record("expected a move")
            return
        }
        #expect(kept.isEmpty)
    }
}
