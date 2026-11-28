import CoreGraphics
import Foundation

/// Rasterized cache of a node's live content.
///
/// Produced by `LiveNode` (or written by the app through `NoteLivePosterContext`) and
/// kept by the note's live coordinator per content, as its poster. The Canvas pass
/// draws it while the content's live view is not shown.
///
/// This is a rendering cache rather than document state: it is not part
/// of undo/redo and may be regenerated at any time.
public struct NoteLiveSnapshot: @unchecked Sendable, Hashable {

    /// Rasterized image content. `CGImage` is an immutable Core Graphics
    /// value; treating it as `Sendable` is safe in practice.
    public let cgImage: CGImage

    /// Pixel scale the image was rendered at, so its logical size matches the content's.
    public let scale: CGFloat

    /// Capture timestamp.
    public let capturedAt: Date

    public init(cgImage: CGImage, scale: CGFloat, capturedAt: Date = .now) {
        self.cgImage = cgImage
        self.scale = scale
        self.capturedAt = capturedAt
    }

    public static func == (lhs: NoteLiveSnapshot, rhs: NoteLiveSnapshot) -> Bool {
        lhs.cgImage === rhs.cgImage
            && lhs.scale == rhs.scale
            && lhs.capturedAt == rhs.capturedAt
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(cgImage))
        hasher.combine(scale)
        hasher.combine(capturedAt)
    }
}
