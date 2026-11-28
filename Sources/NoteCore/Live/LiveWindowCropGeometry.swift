import CoreGraphics

struct LiveWindowCropGeometry: Sendable, Hashable {
    let pixelRect: CGRect

    init(
        contentScreenRect: CGRect,
        windowScreenFrame: CGRect,
        imageSize: CGSize
    ) throws {
        guard windowScreenFrame.width > 0,
              windowScreenFrame.height > 0,
              imageSize.width > 0,
              imageSize.height > 0 else {
            throw LiveSnapshotCaptureError.cropOutsideImage(contentScreenRect)
        }

        let scaleX = imageSize.width / windowScreenFrame.width
        let scaleY = imageSize.height / windowScreenFrame.height
        let minX = ((contentScreenRect.minX - windowScreenFrame.minX) * scaleX)
            .rounded(.toNearestOrAwayFromZero)
        let maxX = ((contentScreenRect.maxX - windowScreenFrame.minX) * scaleX)
            .rounded(.toNearestOrAwayFromZero)
        let minY = ((windowScreenFrame.maxY - contentScreenRect.maxY) * scaleY)
            .rounded(.toNearestOrAwayFromZero)
        let maxY = ((windowScreenFrame.maxY - contentScreenRect.minY) * scaleY)
            .rounded(.toNearestOrAwayFromZero)
        let imageBounds = CGRect(origin: .zero, size: imageSize)
        let candidate = CGRect(
            x: minX,
            y: minY,
            width: max(1, maxX - minX),
            height: max(1, maxY - minY)
        )
        // L-4: a content clipped by the window image would be stretched to its full size
        // by normalization; reject it. One pixel of rounding is tolerated.
        guard imageBounds.insetBy(dx: -1, dy: -1).contains(candidate) else {
            throw LiveSnapshotCaptureError.cropOutsideImage(candidate)
        }
        let clamped = candidate.intersection(imageBounds)
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else {
            throw LiveSnapshotCaptureError.cropOutsideImage(candidate)
        }
        self.pixelRect = clamped.integral
    }
}
