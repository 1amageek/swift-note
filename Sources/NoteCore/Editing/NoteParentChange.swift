/// A content dropped into or out of a container (Stage 3b G-3): its parent before and
/// after the move. `nil` is the top level.
public struct NoteParentChange<ID: Hashable & Sendable>: Sendable, Hashable {
    public let id: ID
    public let before: ID?
    public let after: ID?
    /// The slot of `after` the content was dropped into (Stage 3k S-4); `after` can then
    /// equal `before`. nil when it was not dropped into a slot.
    public let slot: String?

    public init(id: ID, before: ID?, after: ID?, slot: String? = nil) {
        self.id = id
        self.before = before
        self.after = after
        self.slot = slot
    }
}
