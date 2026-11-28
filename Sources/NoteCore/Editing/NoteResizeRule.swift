import CoreGraphics

/// Whether and how far a content can be resized, decided per content by the app.
public struct NoteResizeRule: Sendable, Hashable {
    public var isResizable: Bool
    /// Smallest allowed size in world units.
    public var minimumSize: CGSize
    /// Largest allowed size in world units.
    public var maximumSize: CGSize
    /// Resizing keeps the width-to-height ratio of the frame at the press (for example
    /// text whose font scales with its frame).
    public var keepsAspectRatio: Bool

    public init(
        isResizable: Bool = true,
        minimumSize: CGSize = CGSize(width: 16, height: 16),
        maximumSize: CGSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
        keepsAspectRatio: Bool = false
    ) {
        self.isResizable = isResizable
        self.keepsAspectRatio = keepsAspectRatio
        self.minimumSize = CGSize(width: max(0, minimumSize.width), height: max(0, minimumSize.height))
        self.maximumSize = CGSize(
            width: max(self.minimumSize.width, maximumSize.width),
            height: max(self.minimumSize.height, maximumSize.height)
        )
    }

    public static let fixed = NoteResizeRule(isResizable: false)

    /// `size` clamped into the rule's limits.
    func clamp(_ size: CGSize) -> CGSize {
        CGSize(
            width: min(max(size.width, minimumSize.width), maximumSize.width),
            height: min(max(size.height, minimumSize.height), maximumSize.height)
        )
    }
}
