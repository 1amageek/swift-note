import CoreGraphics

/// Maps world-space coordinates of a note to screen-space coordinates of its view.
///
/// `screen = world * zoom + offset`. A viewport is valid when its offset is finite
/// and its zoom is finite and positive; conversions assume a valid viewport.
public struct Viewport: Sendable, Hashable, Codable {

    public var offset: CGPoint
    public var zoom: CGFloat

    public init(offset: CGPoint = .zero, zoom: CGFloat = 1) {
        self.offset = offset
        self.zoom = zoom
    }

    public var isValid: Bool {
        offset.x.isFinite && offset.y.isFinite && zoom.isFinite && zoom > 0
    }

    public func worldToScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * zoom + offset.x, y: point.y * zoom + offset.y)
    }

    public func screenToWorld(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - offset.x) / zoom, y: (point.y - offset.y) / zoom)
    }

    public func worldToScreen(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x * zoom + offset.x,
            y: rect.origin.y * zoom + offset.y,
            width: rect.width * zoom,
            height: rect.height * zoom
        )
    }

    public func screenToWorld(_ rect: CGRect) -> CGRect {
        CGRect(
            x: (rect.origin.x - offset.x) / zoom,
            y: (rect.origin.y - offset.y) / zoom,
            width: rect.width / zoom,
            height: rect.height / zoom
        )
    }

    /// Returns the viewport moved by a screen-space delta.
    public func panned(by delta: CGSize) -> Viewport {
        Viewport(offset: CGPoint(x: offset.x + delta.width, y: offset.y + delta.height), zoom: zoom)
    }

    /// Returns the viewport zoomed by `factor` around a screen-space anchor, with the
    /// resulting zoom clamped to `limits`. The world point under the anchor stays fixed.
    public func zoomed(by factor: CGFloat, anchor: CGPoint, limits: ClosedRange<CGFloat>) -> Viewport {
        let newZoom = min(max(zoom * factor, limits.lowerBound), limits.upperBound)
        let scale = newZoom / zoom
        return Viewport(
            offset: CGPoint(
                x: anchor.x - (anchor.x - offset.x) * scale,
                y: anchor.y - (anchor.y - offset.y) * scale
            ),
            zoom: newZoom
        )
    }
}
