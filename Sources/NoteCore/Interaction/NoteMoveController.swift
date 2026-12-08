import CoreGraphics
import Observation

/// Lets the app move contents as the pointer would (Stage 3m), for example to go on with a
/// drag in another document it switched to: begin with contents the note shows, move, and
/// end. The note draws the move, finds what it is dropped into, and reports one `.move` edit.
/// All points are in world coordinates.
///
/// ```swift
/// @State private var moves = NoteMoveController<String>()
///
/// Note(selection: $selection) { ... }
///     .noteMoveController(moves)
/// ```
@MainActor
@Observable
public final class NoteMoveController<ID: Hashable & Sendable> {
    @ObservationIgnored private weak var state: SurfaceState<ID>?
    @ObservationIgnored private var index: ContentIndex<ID>?
    @ObservationIgnored private var connectors: ConnectorIndex<ID>?
    @ObservationIgnored private var dropping: DropTargeting<ID>?
    @ObservationIgnored private var grid: CGFloat?
    /// Changes when the controller is attached to another note's state, so a view that read
    /// `draft` before (and so observed no state) reads it again.
    private var attachment = 0

    public init() {}

    /// Stage 3n MD-1: while contents are moved, by the pointer or the app, what a release would
    /// report now: the same changes as the `.move` edit of that release. Nil when nothing is
    /// moved or while the controller is not attached. Observable on every change.
    public var draft: NoteMoveDraft<ID>? {
        _ = attachment
        guard let state, let dropping else { return nil }
        return state.machine.moveDraft(dropTarget: dropping.target(moving: Set(state.machine.overrides.keys)))
    }

    /// Whether the app moves contents now.
    public var isMoving: Bool { state?.machine.isAppMove ?? false }

    func attach(state: SurfaceState<ID>, index: ContentIndex<ID>, connectors: ConnectorIndex<ID>, dropping: DropTargeting<ID>, grid: CGFloat?) {
        if self.state !== state {
            self.state = state
            attachment &+= 1
        }
        self.index = index
        self.connectors = connectors
        self.dropping = dropping
        self.grid = grid
    }

    /// Begins moving contents, with their descendants, held at `location`. False, changing
    /// nothing, while another interaction is active, when one is not present or edited, when
    /// none can move (locked), or when the note is read-only.
    @discardableResult
    public func begin(_ ids: Set<ID>, at location: CGPoint) -> Bool {
        guard let state, let index, let connectors, location.x.isFinite, location.y.isFinite,
              ids.allSatisfy({ index.positionByID[$0] != nil }) else { return false }
        let start = NoteHierarchy.moveSet(ids, index: index)
        guard let first = start.first else { return false }
        return state.beginMove(
            start, at: location,
            hierarchy: NoteHierarchy.hierarchy(start, index: index),
            snap: grid.map { InteractionMachine<ID>.Snap(grid: $0, origin: first.frame.origin) },
            routes: connectors.routes(between: Set(start.map(\.id)))
        )
    }

    /// Moves them with `location`. False when the app moves nothing.
    @discardableResult
    public func move(to location: CGPoint) -> Bool {
        guard location.x.isFinite, location.y.isFinite else { return false }
        return state?.moveMove(to: location) ?? false
    }

    /// Drops them: one `.move` edit, also when they have not moved. False when the app moves
    /// nothing.
    @discardableResult
    public func end() -> Bool {
        guard let state, let dropping else { return false }
        return state.endMove(dropTarget: dropping.target(moving: Set(state.machine.overrides.keys)))
    }

    /// Leaves them where the app's data has them, without an edit. False when the app moves
    /// nothing.
    @discardableResult
    public func cancel() -> Bool {
        state?.cancelMove() ?? false
    }
}
