import CoreGraphics
import Observation
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3e: drafts driven by the pointer or the app (CN-3), their outcomes (CN-4),
/// connection areas (CN-2), the public geometry (CN-1) and moving dashes (CN-5).
@Suite("Note connection drafts")
@MainActor
struct NoteConnectionDraftTests {

    typealias Machine = InteractionMachine<String>

    static let accepted = Machine.ConnectTarget(endpoint: NoteEndpoint("b"), accepted: true)
    static let refused = Machine.ConnectTarget(endpoint: NoteEndpoint("c"), accepted: false)

    @Test("The app begins only when idle; pointer moves and releases leave its draft; it ends with one outcome (CN-3, CN-4)")
    func appDraft() {
        var machine = Machine()
        #expect(machine.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: false, editing: nil).isEmpty)
        #expect(machine.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true, editing: "a").isEmpty, "the edited content")
        #expect(machine.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true, editing: "x") == [
            .setEditing(nil), .event(.began(.connect("a"))),
        ])
        #expect(machine.isAppConnection)
        // The pointer: its moves, presses and releases change nothing.
        machine.move(to: CGPoint(x: 5, y: 5), contents: { _ in [] }, connectTarget: { _, _ in Self.accepted })
        #expect(machine.pressPort(NoteEndpoint("b"), at: .zero, isConnectable: true, selection: ["b"], editing: nil).isEmpty)
        #expect(machine.release(selection: [], isPresent: { _ in true }).isEmpty)
        guard case .connect(let connect) = machine.mode else {
            Issue.record("the app's draft ended")
            return
        }
        #expect(connect.target == nil && connect.current == .zero)
        // The app moves and ends it.
        #expect(machine.moveConnection(to: CGPoint(x: 9, y: 0)) { _, _ in Self.accepted })
        #expect(machine.endConnection(isPresent: { _ in true }) == [
            .edit(.connect(NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))),
            .event(.ended(.connect("a"), committed: true)),
        ])
        #expect(!machine.isActive)
        #expect(machine.endConnection(isPresent: { _ in true }) == nil, "no draft")
        #expect(!machine.moveConnection(to: .zero) { _, _ in nil })
    }

    @Test("The app cannot drive the pointer's draft nor begin during an interaction (CN-3)")
    func pointerDraft() {
        var machine = Machine()
        _ = machine.pressPort(NoteEndpoint("a"), at: .zero, isConnectable: true, selection: ["a"], editing: nil)
        #expect(machine.beginConnection(NoteEndpoint("b"), at: .zero, isConnectable: true, editing: nil).isEmpty)
        #expect(!machine.moveConnection(to: .zero) { _, _ in Self.accepted })
        #expect(machine.endConnection(isPresent: { _ in true }) == nil)
        #expect(machine.isActive && !machine.isAppConnection)
    }

    @Test("An app draft ends rejected over a refused target, with nothing over none (CN-4)")
    func outcomes() {
        func end(_ target: Machine.ConnectTarget?, present: Set<String> = ["a", "b", "c"]) -> [Machine.Effect]? {
            var machine = Machine()
            _ = machine.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true, editing: nil)
            _ = machine.moveConnection(to: .zero) { _, _ in target }
            return machine.endConnection(isPresent: { present.contains($0) })
        }
        #expect(end(Self.refused) == [
            .reject(NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("c"))),
            .event(.ended(.connect("a"), committed: false)),
        ])
        #expect(end(nil) == [.event(.ended(.connect("a"), committed: false))])
        #expect(end(Self.refused, present: ["a", "b"]) == [.event(.ended(.connect("a"), committed: false))], "an absent target")
    }

    @Test("The source disappearing or becoming edited ends the app's draft (K-3); claims and two-finger gestures leave it (CN-3)")
    func leaving() {
        let state = SurfaceState<String>()
        var events: [NoteInteractionEvent<String>] = []
        state.interactionHandler = { events.append($0) }
        #expect(state.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true))
        state.setInputClaimed(true)
        state.setViewportGesture(true)
        state.cancelPointerInteraction()
        #expect(state.machine.isAppConnection, "pointer-side cancellations leave the app's draft")
        state.setInputClaimed(false)
        state.setViewportGesture(false)
        state.appDataChanged(frame: { _ in nil })
        #expect(!state.machine.isActive)
        #expect(events == [.began(.connect("a")), .ended(.connect("a"), committed: false)])

        #expect(state.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true))
        state.editingChanged(to: "a")
        #expect(!state.machine.isActive)
        #expect(state.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true))
        #expect(state.cancelConnection())
        #expect(!state.machine.isActive && !state.cancelConnection())

        state.isReadOnly = true
        #expect(!state.beginConnection(NoteEndpoint("a"), at: .zero, isConnectable: true), "read-only")
    }

    // MARK: - Connection areas (CN-2)

    struct Item: Identifiable {
        let id: String
        var frame: CGRect
    }

    /// "a" at (0, 0, 100, 60) starts at `start`; "b" at (200, 0, 100, 60) is a target with `target`.
    static func targeting(start: NoteConnectionArea, target: NoteConnectionArea) -> ConnectionTargeting<String> {
        var declaration = NoteDeclaration<String>()
        NoteContents([Item(id: "a", frame: CGRect(x: 0, y: 0, width: 100, height: 60))], frame: \.frame) { _ in EmptyView() }
            .connectable(start: start) { _ in true }._declare(into: &declaration)
        NoteContents([Item(id: "b", frame: CGRect(x: 200, y: 0, width: 100, height: 60))], frame: \.frame) { _ in EmptyView() }
            .connectable(target: target) { _ in true }._declare(into: &declaration)
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        retained.append(index)
        return ConnectionTargeting(index: index, sources: declaration.sources, ports: PortRegistry<String>(), rule: { $0.source.content != $0.target.content }, handleSize: 8)
    }

    static var retained: [AnyObject] = []

    @Test("Start areas: ports start nothing here; the border band inside and outside; anywhere on the content (CN-2)")
    func startAreas() {
        let ports = Self.targeting(start: .ports, target: .content)
        #expect(ports.startArea(at: CGPoint(x: 50, y: 2), zoom: 1, editing: nil) == nil)
        let border = Self.targeting(start: .border, target: .content)
        #expect(border.startArea(at: CGPoint(x: 50, y: 4), zoom: 1, editing: nil) == NoteEndpoint("a"), "inside the band")
        #expect(border.startArea(at: CGPoint(x: 50, y: -6), zoom: 1, editing: nil) == NoteEndpoint("a"), "outside the band")
        #expect(border.startArea(at: CGPoint(x: 50, y: 30), zoom: 1, editing: nil) == nil, "the middle")
        // The band is 8 screen points: 12 world units out is off it at zoom 1, on it at 0.5.
        #expect(border.startArea(at: CGPoint(x: 50, y: -12), zoom: 1, editing: nil) == nil)
        #expect(border.startArea(at: CGPoint(x: 50, y: -12), zoom: 0.5, editing: nil) == NoteEndpoint("a"))
        #expect(border.startArea(at: CGPoint(x: 50, y: 4), zoom: 1, editing: "a") == nil, "the edited content")
        let content = Self.targeting(start: .content, target: .content)
        #expect(content.startArea(at: CGPoint(x: 50, y: 30), zoom: 1, editing: nil) == NoteEndpoint("a"))
        #expect(content.startArea(at: CGPoint(x: 50, y: -6), zoom: 1, editing: nil) == nil, "off the content")
    }

    @Test("A press starts at the declared handle port within the handle size, else at the start area (CN-7)")
    func startAtPort() {
        var declaration = NoteDeclaration<String>()
        NoteContents([Item(id: "a", frame: CGRect(x: 0, y: 0, width: 100, height: 60))], frame: \.frame) { _ in EmptyView() }
            .connectable(start: .border) { _ in true }._declare(into: &declaration)
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        Self.retained.append(index)
        let ports = PortRegistry<String>()
        ports.declare("a", ports: [NotePort("out", position: CGPoint(x: 100, y: 30), direction: .trailing, isHandle: true)], size: CGSize(width: 100, height: 60))
        let targeting = ConnectionTargeting(index: index, sources: declaration.sources, ports: ports, rule: { _ in true }, handleSize: 8)
        #expect(targeting.start(at: CGPoint(x: 104, y: 30), zoom: 1, editing: nil) == NoteEndpoint("a", port: "out"), "at the handle")
        #expect(targeting.start(at: CGPoint(x: 50, y: 2), zoom: 1, editing: nil) == NoteEndpoint("a"), "on the border band")
        #expect(targeting.start(at: CGPoint(x: 50, y: 30), zoom: 1, editing: nil) == nil, "the middle")
        #expect(targeting.start(at: CGPoint(x: 112, y: 30), zoom: 1, editing: nil) == nil, "12 points off the handle at zoom 1")
        #expect(targeting.start(at: CGPoint(x: 112, y: 30), zoom: 0.5, editing: nil) == NoteEndpoint("a", port: "out"), "6 screen points at 0.5")
        #expect(targeting.start(at: CGPoint(x: 104, y: 30), zoom: 1, editing: "a") == nil, "the edited content")
        #expect(NoteConnectionController<String>().source(at: CGPoint(x: 104, y: 30)) == nil, "not attached")
    }

    @Test("A reader of the draft from before the note attached the controller hears the draft (CN-3)")
    func observedBeforeAttachment() {
        let controller = NoteConnectionController<String>()
        final class Flag: @unchecked Sendable { var fired = false }
        let attached = Flag()
        withObservationTracking { _ = controller.draft } onChange: { attached.fired = true }
        let state = SurfaceState<String>()
        controller.attach(state: state, targeting: Self.targeting(start: .ports, target: .content), isPresent: { _ in true })
        #expect(attached.fired, "attaching tells the reader to read again")

        let drafted = Flag()
        withObservationTracking { _ = controller.draft } onChange: { drafted.fired = true }
        #expect(controller.begin(from: NoteEndpoint("a"), at: .zero))
        #expect(drafted.fired && controller.draft?.source == NoteEndpoint("a"))

        // Attaching again to the same state (every note update) changes nothing.
        let again = Flag()
        withObservationTracking { _ = controller.draft } onChange: { again.fired = true }
        controller.attach(state: state, targeting: Self.targeting(start: .ports, target: .content), isPresent: { _ in true })
        #expect(!again.fired)
    }

    @Test("Target areas: anywhere, only at ports, only along the border (CN-2)")
    func targetAreas() {
        let source = NoteEndpoint("a")
        let middle = CGPoint(x: 250, y: 30), nearLeading = CGPoint(x: 203, y: 30), nearTop = CGPoint(x: 230, y: 3)
        let content = Self.targeting(start: .ports, target: .content)
        #expect(content.target(from: source, at: middle, zoom: 1)?.endpoint == NoteEndpoint("b"))
        #expect(content.target(from: source, at: nearLeading, zoom: 1)?.endpoint == NoteEndpoint("b", port: NotePort.leading))
        let ports = Self.targeting(start: .ports, target: .ports)
        #expect(ports.target(from: source, at: middle, zoom: 1) == nil)
        #expect(ports.target(from: source, at: nearLeading, zoom: 1)?.endpoint == NoteEndpoint("b", port: NotePort.leading))
        let border = Self.targeting(start: .ports, target: .border)
        #expect(border.target(from: source, at: middle, zoom: 1) == nil)
        #expect(border.target(from: source, at: nearTop, zoom: 1)?.endpoint == NoteEndpoint("b"), "on the border, away from ports")
        #expect(border.target(from: NoteEndpoint("b"), at: nearTop, zoom: 1)?.accepted == false, "the rule judges")
    }

    @Test("A port the content declares is the target before a standard port at the same point (CN-2)")
    func declaredPortFirst() {
        var declaration = NoteDeclaration<String>()
        NoteContents([Item(id: "b", frame: CGRect(x: 200, y: 0, width: 100, height: 60))], frame: \.frame) { _ in EmptyView() }
            .connectable { _ in true }._declare(into: &declaration)
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        Self.retained.append(index)
        let ports = PortRegistry<String>()
        // "in" sits where the standard leading port is; "low" is 6 below it.
        ports.declare("b", ports: [
            NotePort("in", position: CGPoint(x: 0, y: 30), direction: .leading, isHandle: true),
            NotePort("low", position: CGPoint(x: 0, y: 36), direction: .leading, isHandle: true),
        ], size: CGSize(width: 100, height: 60))
        let targeting = ConnectionTargeting(index: index, sources: declaration.sources, ports: ports, rule: { _ in true }, handleSize: 8)
        let source = NoteEndpoint("a")
        #expect(targeting.target(from: source, at: CGPoint(x: 203, y: 30), zoom: 1)?.endpoint == NoteEndpoint("b", port: "in"))
        // Nearer the standard leading port than "low", but "low" is declared and in reach.
        #expect(targeting.target(from: source, at: CGPoint(x: 203, y: 31), zoom: 1)?.endpoint == NoteEndpoint("b", port: "in"))
        #expect(targeting.target(from: source, at: CGPoint(x: 203, y: 35), zoom: 1)?.endpoint == NoteEndpoint("b", port: "low"))
        // Near the standard top port with no declared port in reach: the standard port.
        #expect(targeting.target(from: source, at: CGPoint(x: 250, y: 2), zoom: 1)?.endpoint == NoteEndpoint("b", port: NotePort.top))
    }

    // MARK: - Geometry (CN-1)

    @Test("The public geometry is the internal one: ends at ports and borders, rotated, through joints (CN-1)")
    func geometry() {
        let a = CGRect(x: 0, y: 0, width: 100, height: 60), b = CGRect(x: 300, y: 100, width: 80, height: 40)
        let trailing = NotePort.standard(size: a.size).first { $0.name == NotePort.trailing }
        let style = NoteConnectorStyle(route: .orthogonal, cornerRadius: 4, sourceMark: .dot, targetMark: .arrow)
        let joints = [NoteJoint(CGPoint(x: 200, y: 200))]
        let geometry = NoteConnectorGeometry(
            source: (a, .degrees(30), trailing), target: (b, .zero, nil), joints: joints, style: style
        )
        let registry = PortRegistry<String>()
        let ends = ConnectorGeometry.ends(
            source: (a, NotePort.trailing), target: (b, nil), joints: joints, sourceAngle: .pi / 6, targetAngle: 0
        ) { name, frame, isSource in registry.resolve(isSource ? "a" : "b", port: name, frame: frame, angle: isSource ? .pi / 6 : 0) }
        let shape = ConnectorGeometry.shape(from: ends.0, through: joints, to: ends.1, style: style)
        #expect(geometry.line.description == shape.line.description)
        #expect(geometry.marks.description == shape.marks.description)
        #expect(geometry.labelPoint == shape.labelPoint && geometry.segmentMiddles == shape.segmentMiddles)
        #expect(geometry.source.point == ends.0.point && geometry.target.point == ends.1.point)
        // The border end aims at the joint.
        let border = NoteConnectorGeometry.End.border(of: b, toward: CGPoint(x: 200, y: 200))
        #expect(border == NoteConnectorGeometry.End(ends.1))
    }

    // MARK: - Moving dashes (CN-5)

    @Test("A dash with a speed moves toward the path's end, wraps at its period, and a solid or still line does not (CN-5)")
    func dashPhase() {
        let stroke = RenderSnapshot.ConnectorStroke(path: Path(), color: .black, lineWidth: 1, dash: [6, 4], dashSpeed: 10)
        #expect(stroke.isAnimated)
        #expect(stroke.dashPhase(at: 0) == 0)
        #expect(abs(stroke.dashPhase(at: 0.5) + 5) < 1e-9, "10 units per second backward in the pattern")
        #expect(abs(stroke.dashPhase(at: 1.2) + 2) < 1e-9, "12 wraps at the period of 10")
        let odd = RenderSnapshot.ConnectorStroke(path: Path(), color: .black, lineWidth: 1, dash: [5], dashSpeed: 10)
        #expect(abs(odd.dashPhase(at: 0.9) + 9) < 1e-9, "an odd pattern repeats over twice its sum")
        #expect(!RenderSnapshot.ConnectorStroke(path: Path(), color: .black, lineWidth: 1, dash: [], dashSpeed: 10).isAnimated)
        #expect(!RenderSnapshot.ConnectorStroke(path: Path(), color: .black, lineWidth: 1, dash: [4], dashSpeed: 0).isAnimated)
        #expect(NoteConnectorStyle(dashSpeed: .infinity).dashSpeed == 0)
    }
}
