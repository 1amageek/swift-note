import NoteCore

extension Note {
    /// Installs a flow rule as the note's connection rule: drags are accepted when the
    /// rule accepts them against `connections` (F-1). Store `.connect` edits through
    /// `FlowConnectionRule.normalized(_:portKind:)` so they read output → input.
    ///
    /// ```swift
    /// Note(selection: $selection) {
    ///     NoteContents(nodes, frame: \.frame) { node in
    ///         NodeView(node).flowPorts([.input(), .output()])
    ///     }
    ///     .connectable { _ in true }
    ///     NoteConnectors(edges, connection: \.connection)
    /// }
    /// .flowConnectionRule(rule, connections: edges.map(\.connection)) { endpoint in
    ///     endpoint.port == "in" ? .input : endpoint.port == "out" ? .output : nil
    /// }
    /// ```
    public func flowConnectionRule(
        _ rule: FlowConnectionRule = FlowConnectionRule(),
        connections: [NoteConnection<ID>],
        portKind: @escaping (NoteEndpoint<ID>) -> FlowPortKind?
    ) -> Note {
        noteConnectionRule { connection in
            rule.accepts(connection, existing: connections, portKind: portKind)
        }
    }
}
