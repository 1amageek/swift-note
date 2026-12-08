import CoreGraphics

/// What a release of the contents being moved would report now (Stage 3n MD-1): the same
/// changes as the `.move` edit of that release. An app reads it from
/// `NoteMoveController.draft` to show, during the drag, what the drop will do.
public struct NoteMoveDraft<ID: Hashable & Sendable>: Sendable, Hashable {
    /// The moving contents, with their frames at the press (`before`) and now (`after`).
    public let changes: [NoteFrameChange<ID>]
    /// Connectors whose two ends move, with their joints at the press and now.
    public let routes: [NoteRouteChange<ID>]
    /// The containers and slots the moved roots would be dropped into (G-3, Stage 3k S-4).
    public let parents: [NoteParentChange<ID>]
    /// Whether the app moves them (AM-1) rather than the pointer.
    public let isDrivenByApp: Bool
    /// The pointer's world point (MD-3): the press point plus its way, not snapped. Nil for
    /// the app's move.
    public let pointer: CGPoint?

    public init(
        changes: [NoteFrameChange<ID>], routes: [NoteRouteChange<ID>], parents: [NoteParentChange<ID>],
        isDrivenByApp: Bool, pointer: CGPoint? = nil
    ) {
        self.changes = changes
        self.routes = routes
        self.parents = parents
        self.isDrivenByApp = isDrivenByApp
        self.pointer = pointer
    }
}
