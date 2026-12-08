#if os(macOS)
import AppKit
import SwiftUI

/// macOS hosting view of the surface's SwiftUI content: turns scroll-wheel and magnify
/// events into viewport input and takes keyboard focus. It lives in a
/// `SurfaceContainerView`, which holds the AppKit views of input extensions beside it:
/// SwiftUI owns this view's subviews, so nothing else is added here (N-INPUT-1).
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
    /// Whether the paste action is the note's now (SPEC, Paste).
    var canPaste: (@MainActor () -> Bool)?
    /// The paste action reached the surface, with the screen point it was asked at (none on
    /// macOS); true when the app pasted.
    var onPaste: (@MainActor (CGPoint?) -> Bool)?

    override var acceptsFirstResponder: Bool { true }

    /// The paste action (Command-V, Edit › Paste) answers only while the note can paste, so
    /// otherwise it goes on up the responder chain and Edit › Paste is disabled (SPEC, Paste).
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(paste(_:)) { return canPaste?() ?? false }
        return super.responds(to: aSelector)
    }

    @objc func paste(_ sender: Any?) {
        _ = onPaste?(nil)
    }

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
        if !pan(with: event) { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) {
        if !zoom(with: event) { super.magnify(with: event) }
    }

    /// Pans by a scroll-wheel event; false when no pan handler is set. Also called by the
    /// container for a scroll an extension view passed up.
    func pan(with event: NSEvent) -> Bool {
        guard let onPan else { return false }
        // Line-based wheels report small deltas (lines); scale them to points.
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        onPan(CGSize(width: event.scrollingDeltaX * scale, height: event.scrollingDeltaY * scale))
        return true
    }

    /// Zooms by a magnify event at its location; false when no zoom handler is set.
    func zoom(with event: NSEvent) -> Bool {
        guard let onZoom else { return false }
        let location = convert(event.locationInWindow, from: nil)
        let anchor = CGPoint(x: location.x, y: isFlipped ? location.y : bounds.height - location.y)
        onZoom(1 + event.magnification, anchor)
        return true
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
