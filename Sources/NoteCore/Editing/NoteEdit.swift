/// One committed user operation. NoteCore emits at most one edit per operation and
/// never changes the app's data itself: the app applies `after` (or does not), and
/// can undo by applying `before`.
public enum NoteEdit<ID: Hashable & Sendable>: Sendable, Hashable {
    /// Contents were moved. Every change has the same translation. `routes` holds the
    /// connectors whose two ends both moved: their joints moved with them (J-5).
    /// `parents` holds the moved contents dropped into or out of a container (Stage 3b
    /// G-3): set each one's parent to `after` to accept.
    case move([NoteFrameChange<ID>], routes: [NoteRouteChange<ID>] = [], parents: [NoteParentChange<ID>] = [])
    /// Contents were arranged by a layout, each by its own translation (Stage 3e CN-6,
    /// Flow F2), as one operation. `routes` resets the joints of connectors attached to
    /// arranged contents. Apply every change and route to accept.
    case arrange([NoteFrameChange<ID>], routes: [NoteRouteChange<ID>] = [])
    /// One content was resized.
    case resize(NoteFrameChange<ID>)
    /// A content asked for a size through `noteFitContent` (for example a text box that
    /// follows its text). `after` keeps the origin of `before`.
    case autoResize(NoteFrameChange<ID>)
    /// Contents held in slots need these frames (Stage 3k S-2), because their slots or
    /// their parents moved or changed size. Apply every `after` to accept; it is not an
    /// operation of the user, so not one to undo.
    case fitSlots([NoteFrameChange<ID>])
    /// The user asked to delete these contents (in data order) with the Delete key.
    /// Remove them to accept, possibly after a confirmation; do nothing to decline.
    case delete([ID])
    /// The user dragged from a port to another content and the connection rule accepted
    /// it. Add a connector with this connection to accept.
    case connect(NoteConnection<ID>)
    /// The user moved, inserted or removed a joint of one connector (J-3). Set the
    /// connector's joints to `after` to accept.
    case reroute(NoteRouteChange<ID>)

    /// Every frame change in the edit; empty for `delete`.
    public var changes: [NoteFrameChange<ID>] {
        switch self {
        case .move(let changes, _, _): changes
        case .arrange(let changes, _): changes
        case .resize(let change): [change]
        case .autoResize(let change): [change]
        case .fitSlots(let changes): changes
        case .delete, .connect, .reroute: []
        }
    }
}
