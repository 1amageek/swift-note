/// Begin and end of a pointer interaction, for apps that hold work during one
/// (for example routing or autosave) instead of observing state.
public enum NoteInteractionEvent<ID: Hashable & Sendable>: Sendable, Hashable {

    public enum Kind: Sendable, Hashable {
        /// Moving the given contents.
        case drag(Set<ID>)
        /// Resizing one content.
        case resize(ID)
        /// Rectangle selection.
        case rectangleSelection
        /// Dragging a new connection from a port of this content.
        case connect(ID)
        /// Dragging a joint of this connector.
        case reroute(ID)
        /// The viewport moving: the user's pan or zoom, or a command (Stage 3c V-5).
        case viewport
    }

    case began(Kind)
    /// `committed` is false when the interaction was cancelled.
    case ended(Kind, committed: Bool)
}
