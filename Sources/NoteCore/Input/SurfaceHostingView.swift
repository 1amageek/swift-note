#if os(macOS)
import AppKit
import SwiftUI

/// macOS hosting view that turns scroll-wheel and magnify events into viewport input.
final class SurfaceHostingView<Content: View>: NSHostingView<Content> {

    var onPan: (@MainActor (CGSize) -> Void)?
    var onZoom: (@MainActor (CGFloat, CGPoint) -> Void)?
    var onDelete: (@MainActor () -> Bool)?
    /// Escape that nothing inside the surface handled (an edited content without its own
    /// Escape handler, such as a map); returns true when handled.
    var onEscape: (@MainActor () -> Bool)?
    /// Receives AppKit's click count of each press and its point in this view's flipped
    /// coordinates (the surface's local space).
    var onPress: (@MainActor (Int, CGPoint, Bool) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    /// Screen-space drawing of input extensions above the surface (N-INPUT-1): flipped
    /// like the surface, taking no clicks.
    private(set) lazy var overlayView: NSView = {
        let view = SurfaceOverlayView(frame: bounds)
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        return view
    }()

    /// A click on the surface (not on the live editor, which is a subview and receives
    /// its own clicks) gives the surface keyboard focus, so Delete reaches it.
    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        let local = convert(event.locationInWindow, from: nil)
        let point = isFlipped ? local : CGPoint(x: local.x, y: bounds.height - local.y)
        let flags = event.modifierFlags
        onPress?(event.clickCount, point, flags.contains(.command) || flags.contains(.shift))
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // 51: Delete (backspace), 117: Forward Delete.
        if event.keyCode == 51 || event.keyCode == 117, let onDelete, onDelete() {
            return
        }
        // Escape goes to SwiftUI first, so a handler inside the edited content wins; an
        // Escape nothing handles reaches `escapeCatcher`, the next responder.
        super.keyDown(with: event)
    }

    /// Sits between this view and its superview in the responder chain: an Escape that
    /// neither SwiftUI nor a native view inside handled ends editing there.
    private lazy var escapeCatcher = EscapeCatcher { [weak self] in self?.onEscape?() ?? false }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        interposeEscapeCatcher()
    }

    override var nextResponder: NSResponder? {
        get { super.nextResponder }
        set {
            // AppKit sets the superview as the next responder; keep the catcher in front.
            if newValue === escapeCatcher { super.nextResponder = newValue } else {
                escapeCatcher.nextResponder = newValue
                super.nextResponder = escapeCatcher
            }
        }
    }

    private func interposeEscapeCatcher() {
        let next = super.nextResponder
        guard next !== escapeCatcher else { return }
        escapeCatcher.nextResponder = next
        super.nextResponder = escapeCatcher
    }

    private var isEditing = false

    /// Resigns keyboard focus held by a view inside this host when editing ends. SwiftUI
    /// may keep a removed text field (transparent) in the hierarchy for a while, and its
    /// field editor would otherwise keep receiving typing.
    func setEditing(_ editing: Bool) {
        defer { isEditing = editing }
        guard isEditing, !editing, let window else { return }
        if let responder = window.firstResponder as? NSView, responder.isDescendant(of: self) {
            window.makeFirstResponder(nil)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        SurfaceHostingTesting.acceptsFirstMouse || super.acceptsFirstMouse(for: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let onPan else {
            super.scrollWheel(with: event)
            return
        }
        // Line-based wheels report small deltas (lines); scale them to points.
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        let delta = CGSize(width: event.scrollingDeltaX * scale, height: event.scrollingDeltaY * scale)
        onPan(delta)
    }

    override func magnify(with event: NSEvent) {
        guard let onZoom else {
            super.magnify(with: event)
            return
        }
        let location = convert(event.locationInWindow, from: nil)
        let anchor = CGPoint(x: location.x, y: isFlipped ? location.y : bounds.height - location.y)
        onZoom(1 + event.magnification, anchor)
    }
}
/// The overlay of input extensions: top-left origin like the surface, transparent to
/// clicks.
final class SurfaceOverlayView: NSView {
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SurfaceOverlayView is created in code only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Ends editing on an Escape that reached it unhandled; forwards everything else.
final class EscapeCatcher: NSResponder {
    private let onEscape: @MainActor () -> Bool

    init(onEscape: @escaping @MainActor () -> Bool) {
        self.onEscape = onEscape
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("EscapeCatcher is created in code only")
    }

    override func keyDown(with event: NSEvent) {
        // 53: Escape.
        if event.keyCode == 53, onEscape() { return }
        super.keyDown(with: event)
    }
}
#endif
