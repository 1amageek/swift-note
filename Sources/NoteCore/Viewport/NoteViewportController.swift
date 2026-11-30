import Observation
import SwiftUI

/// Moves a note's viewport from the app (Stage 3c V-1..V-4): set, pan, zoom, fit and
/// center, at once or animated, and observes the live viewport.
///
/// ```swift
/// @State private var viewport = NoteViewportController<String>()
///
/// Note(selection: $selection) { ... }
///     .noteViewportController(viewport)
/// Button("Fit") { viewport.fit(animation: .default) }
/// ```
@MainActor
@Observable
public final class NoteViewportController<ID: Hashable & Sendable> {

    @ObservationIgnored private weak var state: SurfaceState<ID>?
    @ObservationIgnored private weak var index: ContentIndex<ID>?
    @ObservationIgnored private var limits: ClosedRange<CGFloat> = 0.1...4
    /// Changes when the controller is attached to another note's state, so a view that
    /// read the viewport before (and so observed no state) reads it again.
    private var attachment = 0

    public init() {}

    /// The live viewport, observable on every change (V-4), also by a view that read it
    /// before the note attached the controller; the identity viewport while the
    /// controller is not attached.
    public var viewport: Viewport {
        _ = attachment
        return state?.viewport ?? Viewport()
    }

    /// True while the user or an animation moves the viewport (V-4).
    public var isMoving: Bool {
        _ = attachment
        return state?.isViewportMoving ?? false
    }

    /// The note's size in points; zero while not attached.
    public var size: CGSize {
        _ = attachment
        return state?.surfaceSize ?? .zero
    }

    func attach(state: SurfaceState<ID>, index: ContentIndex<ID>, limits: ClosedRange<CGFloat>) {
        if self.state !== state {
            self.state = state
            attachment &+= 1
        }
        self.index = index
        self.limits = limits
    }

    /// Moves to `viewport` (its zoom clamped to the limits).
    @discardableResult
    public func set(_ viewport: Viewport, animation: NoteViewportAnimation? = nil) -> Bool {
        guard let state, viewport.isValid else { return false }
        var target = viewport
        target.zoom = min(max(viewport.zoom, limits.lowerBound), limits.upperBound)
        state.moveViewport(to: target, animation: animation)
        return true
    }

    /// Pans by a screen-space delta.
    @discardableResult
    public func pan(by delta: CGSize, animation: NoteViewportAnimation? = nil) -> Bool {
        guard let state, delta.width.isFinite, delta.height.isFinite else { return false }
        return set(state.viewport.panned(by: delta), animation: animation)
    }

    /// Zooms by `factor` around `anchor` in the note's points (its center when nil).
    @discardableResult
    public func zoom(by factor: CGFloat, anchor: CGPoint? = nil, animation: NoteViewportAnimation? = nil) -> Bool {
        guard let state, factor.isFinite, factor > 0 else { return false }
        let size = state.surfaceSize
        let point = anchor ?? CGPoint(x: size.width / 2, y: size.height / 2)
        return set(state.viewport.zoomed(by: factor, anchor: point, limits: limits), animation: animation)
    }

    /// Fits the given contents (all when nil), by their rotated bounds, with `padding`
    /// points around them (V-2). False when none of them is present or the note has no
    /// size yet.
    @discardableResult
    public func fit(_ ids: Set<ID>? = nil, padding: CGFloat = 40, animation: NoteViewportAnimation? = nil) -> Bool {
        guard let state, let target = viewport(fitting: ids, padding: padding) else { return false }
        state.moveViewport(to: target, animation: animation)
        return true
    }

    /// Centers a content, at `zoom` or the current zoom. False when it is not present.
    @discardableResult
    public func center(on id: ID, zoom: CGFloat? = nil, animation: NoteViewportAnimation? = nil) -> Bool {
        guard let state, let index, let position = index.positionByID[id] else { return false }
        let frame = index.frames[position]
        guard let target = viewport(centeredOn: CGPoint(x: frame.midX, y: frame.midY), zoom: zoom) else { return false }
        state.moveViewport(to: target, animation: animation)
        return true
    }

    /// The viewport that shows the given contents (all when nil), by their rotated bounds,
    /// centered (V-7): at `zoom` when given (`padding` is then not used), else at the
    /// largest zoom at which they fit with `padding` points around them; the zoom clamped to the limits. It moves
    /// nothing: `fit` moves to it, and `set` moves to it with a zoom the app chose. Nil
    /// when none of the contents is present, the note has no size yet, or `zoom` is not
    /// finite and positive.
    public func viewport(fitting ids: Set<ID>? = nil, padding: CGFloat = 40, zoom: CGFloat? = nil) -> Viewport? {
        guard let state, let index else { return nil }
        let positions = ids.map { $0.compactMap { index.positionByID[$0] } } ?? Array(0..<index.count)
        guard let first = positions.first else { return nil }
        let bounds = positions.dropFirst().reduce(index.bounds[first]) { $0.union(index.bounds[$1]) }
        guard let zoom else { return Self.fitting(bounds, in: state.surfaceSize, padding: padding, limits: limits) }
        return viewport(centeredOn: CGPoint(x: bounds.midX, y: bounds.midY), zoom: zoom)
    }

    /// The viewport with the world point `point` at the middle of the note (V-7), at
    /// `zoom` or the current zoom, clamped to the limits. It moves nothing. Nil while the
    /// note has no size, or when `point` or `zoom` is not finite (`zoom` must be positive).
    public func viewport(centeredOn point: CGPoint, zoom: CGFloat? = nil) -> Viewport? {
        guard let state, point.x.isFinite, point.y.isFinite else { return nil }
        if let zoom, !(zoom.isFinite && zoom > 0) { return nil }
        let size = state.surfaceSize
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(max(zoom ?? state.viewport.zoom, limits.lowerBound), limits.upperBound)
        return Viewport(
            offset: CGPoint(x: size.width / 2 - point.x * scale, y: size.height / 2 - point.y * scale),
            zoom: scale
        )
    }

    /// The viewport that shows `bounds` with `padding` points around it in `size`, at the
    /// largest zoom within the limits (V-2).
    static func fitting(_ bounds: CGRect, in size: CGSize, padding: CGFloat, limits: ClosedRange<CGFloat>) -> Viewport? {
        let width = size.width - 2 * padding, height = size.height - 2 * padding
        guard width > 0, height > 0, !bounds.isNull, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        let raw = min(width / max(bounds.width, 1e-9), height / max(bounds.height, 1e-9))
        let zoom = min(max(raw, limits.lowerBound), limits.upperBound)
        return Viewport(
            offset: CGPoint(x: size.width / 2 - bounds.midX * zoom, y: size.height / 2 - bounds.midY * zoom),
            zoom: zoom
        )
    }
}
