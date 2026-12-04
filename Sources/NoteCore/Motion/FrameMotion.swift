import CoreGraphics

/// Contents on their way from where they were drawn to the app's frames (Stage 3l M-1).
/// Only drawing follows it: the app's data, hit testing and edits use the app's frames.
struct FrameMotion<ID: Hashable & Sendable> {
    let animation: NoteViewportAnimation
    let start: [ID: CGRect]
    var progress: Double = 0

    /// Where a content is drawn on its way to `target`. A container's size follows; another
    /// content has its new size at once, so it is laid out once (M-3).
    func frame(_ id: ID, target: CGRect, sizeFollows: Bool) -> CGRect? {
        guard progress < 1, let from = start[id] else { return nil }
        let p = CGFloat(progress)
        func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        return CGRect(
            x: between(from.minX, target.minX), y: between(from.minY, target.minY),
            width: sizeFollows ? between(from.width, target.width) : target.width,
            height: sizeFollows ? between(from.height, target.height) : target.height
        )
    }
}
