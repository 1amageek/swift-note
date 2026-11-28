import CoreGraphics

/// One content's frame before and after a committed operation.
public struct NoteFrameChange<ID: Hashable & Sendable>: Sendable, Hashable {
    public let id: ID
    /// The app's frame when the operation was committed.
    public let before: CGRect
    /// The frame the operation produced. Always differs from `before`.
    public let after: CGRect

    public init(id: ID, before: CGRect, after: CGRect) {
        self.id = id
        self.before = before
        self.after = after
    }
}
