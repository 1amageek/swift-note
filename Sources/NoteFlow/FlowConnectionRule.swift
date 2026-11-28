import NoteCore

/// Which connections a flow graph allows (F-1).
public struct FlowConnectionRule: Sendable, Hashable {
    public var allowsSelfLoops: Bool
    public var allowsDuplicates: Bool
    /// Most connections an input port accepts; nil for no limit.
    public var maximumPerInput: Int?

    public init(allowsSelfLoops: Bool = false, allowsDuplicates: Bool = false, maximumPerInput: Int? = nil) {
        self.allowsSelfLoops = allowsSelfLoops
        self.allowsDuplicates = allowsDuplicates
        self.maximumPerInput = maximumPerInput.map { max(0, $0) }
    }

    /// The connection read output → input: itself, reversed, or nil when neither
    /// direction runs from a port that can start to a port that can end. An endpoint
    /// without a kind (no port, a content's standard ports, an unknown port) is not a
    /// flow port and connects nowhere; give a port `.both` to let it start and end.
    public func normalized<ID>(
        _ connection: NoteConnection<ID>,
        portKind: (NoteEndpoint<ID>) -> FlowPortKind?
    ) -> NoteConnection<ID>? {
        guard let source = portKind(connection.source), let target = portKind(connection.target) else { return nil }
        if source.canStart, target.canEnd { return connection }
        if target.canStart, source.canEnd { return connection.reversed }
        return nil
    }

    /// Whether the connection may be added to `existing` (F-1).
    public func accepts<ID>(
        _ connection: NoteConnection<ID>,
        existing: [NoteConnection<ID>],
        portKind: (NoteEndpoint<ID>) -> FlowPortKind?
    ) -> Bool {
        guard let candidate = normalized(connection, portKind: portKind) else { return false }
        if !allowsSelfLoops, candidate.source.content == candidate.target.content { return false }
        let normalizedExisting = existing.map { normalized($0, portKind: portKind) ?? $0 }
        if !allowsDuplicates, normalizedExisting.contains(where: { $0.source == candidate.source && $0.target == candidate.target }) {
            return false
        }
        if let maximumPerInput, normalizedExisting.filter({ $0.target == candidate.target }).count >= maximumPerInput {
            return false
        }
        return true
    }
}
