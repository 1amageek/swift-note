import CoreGraphics
import NoteFlow
import NoteCore
import Testing

/// The directed-graph rule (F-1).
@Suite("Flow connection rule")
struct FlowConnectionRuleTests {

    static func kind(_ endpoint: NoteEndpoint<String>) -> FlowPortKind? {
        switch endpoint.port {
        case "in": .input
        case "out": .output
        case "io": .both
        default: nil
        }
    }

    static func link(_ a: String, _ ap: String?, _ b: String, _ bp: String?) -> NoteConnection<String> {
        NoteConnection(source: NoteEndpoint(a, port: ap), target: NoteEndpoint(b, port: bp))
    }

    @Test("Connections read output → input; input → output is reversed; output → output and input → input are refused", .timeLimit(.minutes(1)))
    func direction() {
        let rule = FlowConnectionRule()
        #expect(rule.normalized(Self.link("a", "out", "b", "in"), portKind: Self.kind) == Self.link("a", "out", "b", "in"))
        #expect(rule.normalized(Self.link("b", "in", "a", "out"), portKind: Self.kind) == Self.link("a", "out", "b", "in"))
        #expect(rule.normalized(Self.link("a", "out", "b", "out"), portKind: Self.kind) == nil)
        #expect(!rule.accepts(Self.link("a", "in", "b", "in"), existing: [], portKind: Self.kind))
        #expect(!rule.accepts(Self.link("a", nil, "b", "in"), existing: [], portKind: Self.kind), "no port is not a flow port")
        #expect(!rule.accepts(Self.link("a", "out", "b", nil), existing: [], portKind: Self.kind), "a drop on a node's body")
        #expect(!rule.accepts(Self.link("a", "trailing", "b", "in"), existing: [], portKind: Self.kind), "a standard port")
        #expect(rule.normalized(Self.link("a", "out", "b", nil), portKind: Self.kind) == nil)
        #expect(rule.accepts(Self.link("a", "io", "b", "io"), existing: [], portKind: Self.kind))
    }

    @Test("Self-loops and duplicates are refused unless allowed; duplicates match in either drag direction", .timeLimit(.minutes(1)))
    func loopsAndDuplicates() {
        let existing = [Self.link("a", "out", "b", "in")]
        #expect(!FlowConnectionRule().accepts(Self.link("a", "out", "a", "in"), existing: [], portKind: Self.kind))
        #expect(FlowConnectionRule(allowsSelfLoops: true).accepts(Self.link("a", "out", "a", "in"), existing: [], portKind: Self.kind))
        #expect(!FlowConnectionRule().accepts(Self.link("b", "in", "a", "out"), existing: existing, portKind: Self.kind))
        #expect(FlowConnectionRule(allowsDuplicates: true).accepts(Self.link("a", "out", "b", "in"), existing: existing, portKind: Self.kind))
        #expect(FlowConnectionRule().accepts(Self.link("c", "out", "b", "in"), existing: existing, portKind: Self.kind))
    }

    @Test("An input accepts at most its maximum", .timeLimit(.minutes(1)))
    func maximum() {
        let rule = FlowConnectionRule(maximumPerInput: 1)
        let existing = [Self.link("a", "out", "b", "in")]
        #expect(!rule.accepts(Self.link("c", "out", "b", "in"), existing: existing, portKind: Self.kind))
        #expect(rule.accepts(Self.link("c", "out", "d", "in"), existing: existing, portKind: Self.kind))
        #expect(!FlowConnectionRule(maximumPerInput: 0).accepts(Self.link("c", "out", "d", "in"), existing: [], portKind: Self.kind))
        #expect(!rule.accepts(Self.link("c", "out", "b", nil), existing: existing, portKind: Self.kind), "a full input cannot be bypassed through the node's body")
    }

    @Test("Ports sit inside the node on their side", .timeLimit(.minutes(1)))
    func portNames() {
        #expect(FlowPort.input().kind == .input && FlowPort.input().side == .leading)
        #expect(FlowPort.output().kind == .output && FlowPort.output().side == .trailing)
        #expect(FlowPort("x", kind: .both, side: .top, offset: 2).offset == 1)
    }
}
