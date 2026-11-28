#if os(macOS)
import CoreGraphics
import Foundation

@MainActor
struct LiveMountedWindowSnapshotter {
    let capturer: any LiveWindowCapturing

    func snapshot(
        windowID: CGWindowID,
        contentScreenRect: CGRect,
        windowScreenFrame: CGRect,
        logicalSize: CGSize,
        scale: CGFloat
    ) async throws -> NoteLiveSnapshot {
        let fullWindowImage = try await capturer.capture(windowID: windowID)
        guard !Task.isCancelled else {
            throw CancellationError()
        }
        let cropGeometry = try LiveWindowCropGeometry(
            contentScreenRect: contentScreenRect,
            windowScreenFrame: windowScreenFrame,
            imageSize: CGSize(
                width: fullWindowImage.width,
                height: fullWindowImage.height
            )
        )
        guard let croppedImage = fullWindowImage.cropping(to: cropGeometry.pixelRect) else {
            throw LiveSnapshotCaptureError.imageUnavailable
        }
        let snapshot = NoteLiveSnapshot(cgImage: croppedImage, scale: scale)
        try LiveSnapshotQuality.validate(
            snapshot,
            logicalSize: logicalSize,
            requiredScale: scale
        )
        return snapshot
    }
}
#endif
