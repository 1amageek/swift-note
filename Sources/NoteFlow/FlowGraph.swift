import CoreGraphics
import NoteCore

/// A flow graph as a layout reads it (Stage F2): nodes with their frames and the
/// connectors between them.
public struct FlowGraph<ID: Hashable & Sendable>: Sendable, Hashable {

    public struct Node: Sendable, Hashable {
        public var id: ID
        public var frame: CGRect
        /// A fixed node keeps its place (for example a locked content).
        public var isFixed: Bool

        public init(id: ID, frame: CGRect, isFixed: Bool = false) {
            self.id = id
            self.frame = frame
            self.isFixed = isFixed
        }
    }

    public struct Connector: Sendable, Hashable {
        public var id: ID
        public var connection: NoteConnection<ID>

        public init(id: ID, connection: NoteConnection<ID>) {
            self.id = id
            self.connection = connection
        }
    }

    public var nodes: [Node]
    public var connectors: [Connector]

    public init(nodes: [Node], connectors: [Connector] = []) {
        self.nodes = nodes
        self.connectors = connectors
    }

    /// Runs `layout` and returns its result as one `NoteEdit.arrange` (F2-1), to apply
    /// through the same path as the user's edits: a change for every node whose origin
    /// changed (keeping its size), and the joints reset of every connector with joints
    /// attached to one. Nil when nothing changes.
    ///
    /// - Throws: `FlowLayoutError` when the layout throws or returns a non-finite origin
    ///   (F2-2); nothing is to be applied then.
    public func arrangement(by layout: some FlowLayout) throws(FlowLayoutError) -> NoteEdit<ID>? {
        let origins: [ID: CGPoint]
        do {
            origins = try layout.origins(for: self)
        } catch {
            throw .layoutFailed(error)
        }
        var changes: [NoteFrameChange<ID>] = []
        var moved = Set<ID>()
        for node in nodes where !node.isFixed {
            guard let origin = origins[node.id] else { continue }
            guard origin.x.isFinite, origin.y.isFinite else { throw .nonFiniteOrigin }
            guard origin != node.frame.origin, moved.insert(node.id).inserted else { continue }
            changes.append(NoteFrameChange(id: node.id, before: node.frame, after: CGRect(origin: origin, size: node.frame.size)))
        }
        guard !changes.isEmpty else { return nil }
        let routes = connectors.compactMap { connector -> NoteRouteChange<ID>? in
            let connection = connector.connection
            guard !connection.joints.isEmpty,
                  moved.contains(connection.source.content) || moved.contains(connection.target.content) else { return nil }
            return NoteRouteChange(id: connector.id, before: connection.joints, after: [])
        }
        return .arrange(changes, routes: routes)
    }
}
