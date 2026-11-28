import CoreGraphics
import Foundation

enum LiveSnapshotQuality {
    static func validate(
        _ snapshot: NoteLiveSnapshot,
        logicalSize: CGSize,
        requiredScale: CGFloat
    ) throws {
        let requiredPixelSize = try LiveSnapshotNormalizer.pixelSize(
            logicalSize: logicalSize,
            scale: requiredScale
        )
        let sourcePixelSize = CGSize(
            width: snapshot.cgImage.width,
            height: snapshot.cgImage.height
        )
        guard sourcePixelSize.width >= requiredPixelSize.width,
              sourcePixelSize.height >= requiredPixelSize.height else {
            throw LiveSnapshotCaptureError.insufficientResolution(
                sourcePixelSize: sourcePixelSize,
                requiredPixelSize: requiredPixelSize
            )
        }
    }

    /// Normalizes to exactly `size × scale` pixels, where `scale` is `maximumScale`, or
    /// the snapshot's own scale when it has fewer pixels, never below `minimumScale`
    /// (L-4, L-7).
    static func normalize(
        _ snapshot: NoteLiveSnapshot,
        logicalSize: CGSize,
        minimumScale: CGFloat,
        maximumScale: CGFloat
    ) throws -> NoteLiveSnapshot {
        try validate(snapshot, logicalSize: logicalSize, requiredScale: minimumScale)
        let available = min(
            CGFloat(snapshot.cgImage.width) / logicalSize.width,
            CGFloat(snapshot.cgImage.height) / logicalSize.height
        )
        let scale = max(minimumScale, min(maximumScale, available))
        return try LiveSnapshotNormalizer.normalize(snapshot, logicalSize: logicalSize, scale: scale)
    }

    static func normalize(
        _ snapshot: NoteLiveSnapshot,
        logicalSize: CGSize,
        scale: CGFloat
    ) throws -> NoteLiveSnapshot {
        try validate(
            snapshot,
            logicalSize: logicalSize,
            requiredScale: scale
        )
        return try LiveSnapshotNormalizer.normalize(
            snapshot,
            logicalSize: logicalSize,
            scale: scale
        )
    }
}
