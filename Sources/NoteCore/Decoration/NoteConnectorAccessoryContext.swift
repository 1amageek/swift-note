import CoreGraphics

/// A selected connector an accessory is placed on (Stage 3d T-6).
public struct NoteConnectorAccessoryContext<ID: Hashable & Sendable>: Sendable, Hashable {
    public let id: ID
    /// The connector's label point, in the note's screen points.
    public let point: CGPoint
}
