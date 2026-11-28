import CoreGraphics

/// A pluggable graph layout (Stage F2): new origins for a graph's nodes. Flow ships no
/// algorithm; the app plugs its own and applies the result with
/// `FlowGraph.arrangement(by:)`.
public protocol FlowLayout {
    /// New top-left origins by node ID. Nodes left out keep their place; fixed nodes and
    /// IDs not in the graph are ignored (F2-1).
    func origins<ID: Hashable & Sendable>(for graph: FlowGraph<ID>) throws -> [ID: CGPoint]
}
