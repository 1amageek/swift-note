import CoreGraphics

/// What a `LiveNode`'s live content can read about its state.
public struct NoteLiveContext: Sendable, Hashable {
    /// The live view takes input (the content is edited).
    public let isInteractive: Bool
    /// The content's size in world units.
    public let size: CGSize
}
