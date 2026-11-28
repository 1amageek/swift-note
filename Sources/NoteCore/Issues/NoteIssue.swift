/// A problem found in the data or viewport a note was given. Contents with an
/// issue are not drawn; the issue is reported to the app instead.
public enum NoteIssue<ID: Hashable & Sendable>: Sendable, Hashable {
    /// An element repeats the ID of an earlier element; only the first one is shown.
    case duplicateID(ID)
    /// An element's frame is not finite or has a non-positive size.
    case invalidFrame(ID)
    /// A viewport from the app's binding is not finite or has a non-positive zoom.
    case invalidViewport(Viewport)
    /// A connector's source or target is not a present content; it is not drawn.
    case danglingConnector(ID)
    /// A content's parent is not a present content; the link is ignored (Stage 3b G-1).
    case missingParent(ID)
    /// A content's parent links lead back to it; its link is ignored (Stage 3b G-1).
    case parentCycle(ID)
}
