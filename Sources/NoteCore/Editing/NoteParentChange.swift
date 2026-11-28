/// A content dropped into or out of a container (Stage 3b G-3): its parent before and
/// after the move. `nil` is the top level.
public struct NoteParentChange<ID: Hashable & Sendable>: Sendable, Hashable {
    public let id: ID
    public let before: ID?
    public let after: ID?

    public init(id: ID, before: ID?, after: ID?) {
        self.id = id
        self.before = before
        self.after = after
    }
}
