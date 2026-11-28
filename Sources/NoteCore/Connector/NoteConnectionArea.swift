/// Where on a content a connection drag starts or ends (Stage 3e CN-2).
public enum NoteConnectionArea: Sendable, Hashable {
    /// At a port: within the handle size of one.
    case ports
    /// Along the content's border: within the handle size of it, inside or outside.
    case border
    /// Anywhere on the content.
    case content
}
