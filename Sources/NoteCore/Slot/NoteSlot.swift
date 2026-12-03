import CoreGraphics

/// A place inside a content that holds another content of the note (Stage 3k), such as a
/// table's cell. A content view declares its slots with `@Environment(\.noteContentSlots)`.
public struct NoteSlot: Sendable, Hashable {
    /// Unique in the content.
    public let name: String
    /// In the view's coordinates at the size it declares.
    public let frame: CGRect
    /// The name of the content it holds (`NoteContents.heldAs`); nil for none.
    public let holds: String?
    /// Whether a dragged content may be dropped into it.
    public let accepts: Bool

    public init(name: String, frame: CGRect, holds: String? = nil, accepts: Bool = false) {
        self.name = name
        self.frame = frame
        self.holds = holds
        self.accepts = accepts
    }
}
