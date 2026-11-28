import CoreGraphics

/// An offscreen rendering of a note's region (Stage 3f D-3).
public struct NoteSnapshot<ID: Hashable & Sendable>: Sendable {
    /// The region's contents, connectors and layers; transparent where nothing is drawn.
    public let image: CGImage
    /// The world region the image shows.
    public let region: CGRect
    /// What the image does not show as it is: live contents without a poster (drawn as
    /// their placeholder), contents that are loading, and connectors attached to ports
    /// their contents declare from their views (drawn at the border instead).
    public let incomplete: Set<ID>
}

/// Why a snapshot was not rendered (Stage 3f D-3).
public enum NoteSnapshotError: Error, Sendable, Hashable {
    /// The region is empty or not finite, or there are no contents to bound.
    case emptyRegion
    /// The image would be wider or taller than `NoteSnapshotError.maximumPixels`.
    case tooLarge
    /// The renderer produced no image.
    case renderFailed

    /// The largest width and height of a snapshot image, in pixels.
    public static let maximumPixels = 16_384
}
