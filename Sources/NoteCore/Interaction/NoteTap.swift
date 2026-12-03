import CoreGraphics

/// What a tap, click or external drag is over (Stage 3d T-1, T-2): found as a press finds
/// it, a content before a connector before empty space; a connector comes before a content
/// declared behind the connectors (Stage 2b Z-2).
public enum NoteTarget<ID: Hashable & Sendable>: Sendable, Hashable {
    /// A content, editable or not.
    case content(ID)
    /// A connector.
    case connector(ID)
    /// Empty space.
    case empty
}

/// A tap or click on the note (Stage 3d T-1): what it landed on, where, and how many.
public struct NoteTap<ID: Hashable & Sendable>: Sendable, Hashable {
    public typealias Target = NoteTarget<ID>

    public let target: Target
    /// World-space point (for example, to create a content there).
    public let location: CGPoint
    /// 1 for a tap or click, 2 for a double tap or double click.
    public let count: Int

    public init(target: Target, location: CGPoint, count: Int) {
        self.target = target
        self.location = location
        self.count = count
    }
}
