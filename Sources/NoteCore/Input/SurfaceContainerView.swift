#if os(macOS)
import AppKit
import SwiftUI

/// macOS surface host (N-INPUT-1): a flipped container holding, from bottom to top, the
/// surface's hosting view, the overlay of input extensions and the views extensions add.
/// They are siblings, so SwiftUI keeps sole ownership of the hosting view's subviews, and
/// AppKit's hit test asks the extension views (topmost first) before the surface.
final class SurfaceContainerView<Content: View>: NSView {

    let hosting: SurfaceHostingView<Content>
    /// Screen-space drawing of input extensions above the surface: flipped like the
    /// surface, taking no clicks.
    let overlayView: NSView

    init(rootView: Content) {
        hosting = SurfaceHostingView(rootView: rootView)
        overlayView = SurfaceOverlayView(frame: .zero)
        super.init(frame: .zero)
        // The container's frame comes from SwiftUI; the hosting view fills it and adds no
        // size constraints of its own (they would compete with the autoresizing mask).
        hosting.sizingOptions = []
        for view in [hosting, overlayView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SurfaceContainerView is created in code only")
    }

    override var isFlipped: Bool { true }

    /// A scroll an extension view passed up pans the surface as if it had landed there.
    override func scrollWheel(with event: NSEvent) {
        if !hosting.pan(with: event) { super.scrollWheel(with: event) }
    }

    /// A magnify an extension view passed up zooms the surface at the event's location.
    override func magnify(with event: NSEvent) {
        if !hosting.zoom(with: event) { super.magnify(with: event) }
    }
}
#endif
