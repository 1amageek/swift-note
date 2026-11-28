import CoreGraphics
import NoteFlow
import NoteCore
import Testing

/// Stage F2: a pluggable layout applied as one edit (F2-1), and its failures (F2-2).
@Suite("Flow layout")
struct FlowLayoutTests {

    /// Places nodes in a row by their order, 100 apart, from x 0.
    struct Row: FlowLayout {
        var extra: [String: CGPoint] = [:]
        func origins<ID: Hashable & Sendable>(for graph: FlowGraph<ID>) throws -> [ID: CGPoint] {
            var result: [ID: CGPoint] = [:]
            for (index, node) in graph.nodes.enumerated() { result[node.id] = CGPoint(x: CGFloat(index) * 100, y: 0) }
            for (key, value) in extra { if let id = key as? ID { result[id] = value } }
            return result
        }
    }

    struct Failing: FlowLayout {
        struct Failure: Error {}
        func origins<ID: Hashable & Sendable>(for graph: FlowGraph<ID>) throws -> [ID: CGPoint] { throw Failure() }
    }

    static let joints = [NoteJoint(CGPoint(x: 5, y: 5))]

    static func graph() -> FlowGraph<String> {
        FlowGraph(
            nodes: [
                .init(id: "a", frame: CGRect(x: 0, y: 0, width: 50, height: 30)),
                .init(id: "b", frame: CGRect(x: 40, y: 80, width: 60, height: 20)),
                .init(id: "c", frame: CGRect(x: 0, y: 300, width: 10, height: 10), isFixed: true),
                .init(id: "d", frame: CGRect(x: 300, y: 0, width: 10, height: 10)),
            ],
            connectors: [
                .init(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"), joints: joints)),
                .init(id: "bc", connection: NoteConnection(source: NoteEndpoint("b"), target: NoteEndpoint("c"))),
                .init(id: "cd", connection: NoteConnection(source: NoteEndpoint("c"), target: NoteEndpoint("d"), joints: joints)),
            ]
        )
    }

    @Test("One arrange edit: changed nodes keep their size; fixed, unchanged and unknown nodes are not changed; routes of moved nodes reset (F2-1)")
    func arrangement() throws {
        let edit = try Self.graph().arrangement(by: Row(extra: ["zz": CGPoint(x: 1, y: 1)]))
        guard case .arrange(let changes, let routes) = edit else {
            Issue.record("expected an arrange edit, got \(String(describing: edit))")
            return
        }
        // a stays at (0, 0); b moves to (100, 0); c is fixed; d is already at (300, 0).
        #expect(changes == [NoteFrameChange(id: "b", before: CGRect(x: 40, y: 80, width: 60, height: 20), after: CGRect(x: 100, y: 0, width: 60, height: 20))])
        // ab touches b and has joints; bc has none; cd touches no moved node.
        #expect(routes == [NoteRouteChange(id: "ab", before: Self.joints, after: [])])
    }

    @Test("Nothing to change is no edit (F2-1)")
    func noChange() throws {
        let graph = FlowGraph(nodes: [FlowGraph<String>.Node(id: "a", frame: CGRect(x: 0, y: 0, width: 5, height: 5))])
        #expect(try graph.arrangement(by: Row()) == nil)
    }

    @Test("A throwing layout or a non-finite origin is a typed error (F2-2)")
    func failures() {
        #expect {
            _ = try Self.graph().arrangement(by: Failing())
        } throws: { error in
            if case FlowLayoutError.layoutFailed(let underlying) = error { underlying is Failing.Failure } else { false }
        }
        #expect {
            _ = try Self.graph().arrangement(by: Row(extra: ["d": CGPoint(x: CGFloat.nan, y: 0)]))
        } throws: { error in
            if case FlowLayoutError.nonFiniteOrigin = error { true } else { false }
        }
    }
}
