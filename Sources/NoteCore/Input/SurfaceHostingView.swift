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
    /// Copy, cut and duplicate (SPEC, Copy).
    var copyActions = NoteHostCopyActions()
    /// Holds on empty space (SPEC, Holding Empty Space).
    var holds = NoteHostHolds()

    /// How long a left click is held still before it is a hold (UIKit's long-press duration).
    static var holdDuration: TimeInterval { 0.5 }
    /// How far a held click may move before the hold duration and still be a hold.
    static var holdSlop: CGFloat { 10 }
    /// The point of the left press that may become a hold, and the wait for it.
    private var pendingHold: (point: CGPoint, wait: Timer)?
    /// A hold is under way, begun by the left or the secondary button.
    private var holdButton: NSEvent.EventType?

    override var acceptsFirstResponder: Bool { true }

    /// A click on the surface (not on the live editor, which is a subview and receives
    /// its own clicks) gives the surface keyboard focus, so Delete reaches it.
    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        let local = convert(event.locationInWindow, from: nil)
        let point = isFlipped ? local : CGPoint(x: local.x, y: bounds.height - local.y)
        let flags = event.modifierFlags
        let additive = flags.contains(.command) || flags.contains(.shift)
        onPress?(event.clickCount, point, additive)
        super.mouseDown(with: event)
        // A click held still may become a hold (SPEC, Holding Empty Space): the note decides
        // once the press has begun its rectangle.
        cancelPendingHold()
        if holds.isOffered(), event.clickCount == 1, !additive {
            // A run-loop timer in the common modes: it fires while AppKit delivers the press's
            // events, in whatever mode the run loop is then.
            let wait = Timer(timeInterval: Self.holdDuration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.holdWaitEnded() }
            }
            RunLoop.main.add(wait, forMode: .common)
            pendingHold = (point, wait)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = surfacePoint(of: event)
        if let pending = pendingHold, hypot(point.x - pending.point.x, point.y - pending.point.y) > Self.holdSlop {
            cancelPendingHold()
        }
        if holdButton == .leftMouseDown {
            holds.update(.moved, point)
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        cancelPendingHold()
        if holdButton == .leftMouseDown {
            holdButton = nil
            holds.update(.ended, surfacePoint(of: event))
        }
        super.mouseUp(with: event)
    }

    /// A secondary click (a right click, a two-finger click) on empty space begins a hold; it
    /// opens no context menu then. Elsewhere it goes on as before.
    override func rightMouseDown(with event: NSEvent) {
        cancelPendingHold()
        if holdButton == nil, holds.isOffered(), holds.begin(surfacePoint(of: event), false) {
            holdButton = .rightMouseDown
            return
        }
        super.rightMouseDown(with: event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard holdButton == .rightMouseDown else {
            super.rightMouseDragged(with: event)
            return
        }
        holds.update(.moved, surfacePoint(of: event))
    }

    override func rightMouseUp(with event: NSEvent) {
        guard holdButton == .rightMouseDown else {
            super.rightMouseUp(with: event)
            return
        }
        holdButton = nil
        holds.update(.ended, surfacePoint(of: event))
    }

    private func holdWaitEnded() {
        guard let pending = pendingHold else { return }
        pendingHold = nil
        if holdButton == nil, holds.begin(pending.point, true) {
            holdButton = .leftMouseDown
        }
    }

    private func cancelPendingHold() {
        pendingHold?.wait.invalidate()
        pendingHold = nil
    }

    /// An event's point in this view's flipped coordinates (the surface's local space).
    private func surfacePoint(of event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return isFlipped ? local : CGPoint(x: local.x, y: bounds.height - local.y)
    }

    override func keyDown(with event: NSEvent) {
        // 51: Delete (backspace), 117: Forward Delete.
        if event.keyCode == 51 || event.keyCode == 117, let onDelete, onDelete() {
            return
        }
        // Escape goes to SwiftUI first, so a handler inside the edited content wins; an
        // Escape nothing handles reaches `surfaceResponder`, the next responder.
        super.keyDown(with: event)
    }

    /// Sits between this view and its superview in the responder chain: an Escape that
    /// neither SwiftUI nor a native view inside handled ends editing there, and the paste
    /// action is taken there (SPEC, Paste). Not this view: NSHostingView validates the menu
    /// items it is the target of and disables Edit › Paste, and so Command-V.
    private lazy var surfaceResponder = SurfaceResponder(
        onEscape: { [weak self] in self?.onEscape?() ?? false },
        canPaste: { [weak self] in self?.canPaste?() ?? false },
        onPaste: { [weak self] in _ = self?.onPaste?(nil) },
        copyActions: { [weak self] in
            // Only while the surface has the keys: a text view being typed in sits before it
            // in the chain, and an action it does not answer (`duplicate:`) must not reach the
            // note through it (SPEC, Copy, C-1).
            guard let self, self.window?.firstResponder === self else { return NoteHostCopyActions() }
            return self.copyActions
        }
    )

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        interposeSurfaceResponder()
    }

    override var nextResponder: NSResponder? {
        get { super.nextResponder }
        set {
            // AppKit sets the superview as the next responder; keep the catcher in front.
            if newValue === surfaceResponder { super.nextResponder = newValue } else {
                surfaceResponder.nextResponder = newValue
                super.nextResponder = surfaceResponder
            }
        }
    }

    private func interposeSurfaceResponder() {
        let next = super.nextResponder
        guard next !== surfaceResponder else { return }
        surfaceResponder.nextResponder = next
        super.nextResponder = surfaceResponder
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

    private var keysRevision = 0

    /// Takes keyboard focus from a view inside this host when `revision` is new (Stage 3o
    /// TT-6): the edited content's text input went away, and its keys are the note's again.
    func takeKeys(revision: Int) {
        guard revision != keysRevision else { return }
        keysRevision = revision
        guard let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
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
final class SurfaceResponder: NSResponder {
    private let onEscape: @MainActor () -> Bool
    private let canPaste: @MainActor () -> Bool
    private let onPaste: @MainActor () -> Void
    private let copyActions: @MainActor () -> NoteHostCopyActions

    init(
        onEscape: @escaping @MainActor () -> Bool, canPaste: @escaping @MainActor () -> Bool, onPaste: @escaping @MainActor () -> Void,
        copyActions: @escaping @MainActor () -> NoteHostCopyActions
    ) {
        self.onEscape = onEscape
        self.canPaste = canPaste
        self.onPaste = onPaste
        self.copyActions = copyActions
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SurfaceResponder is created in code only")
    }

    /// The paste action (Command-V, Edit › Paste) answers only while the note can paste, so
    /// otherwise it goes on up the responder chain and Edit › Paste is disabled (SPEC, Paste).
    /// A plain responder: the menu validates nothing on it, so the item is enabled.
    ///
    /// `responds(to:)` is NSObject's and not isolated, while the note's state is the main
    /// actor's. AppKit asks on the main thread as it routes an action or validates a menu; a
    /// question from another thread cannot read the note, so these actions are not offered there.
    override func responds(to aSelector: Selector!) -> Bool {
        let gated = aSelector == #selector(paste(_:)) || aSelector == #selector(copy(_:))
            || aSelector == #selector(cut(_:)) || aSelector == #selector(duplicate(_:))
        guard gated else { return super.responds(to: aSelector) }
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            if aSelector == #selector(paste(_:)) { return canPaste() }
            // Copy, cut and duplicate likewise (SPEC, Copy, C-1): a text view being edited is
            // found first and takes them.
            let actions = copyActions()
            if aSelector == #selector(copy(_:)) { return actions.canCopy() }
            if aSelector == #selector(cut(_:)) { return actions.canCut() }
            return actions.canDuplicate()
        }
    }

    @objc func paste(_ sender: Any?) {
        onPaste()
    }

    @objc func copy(_ sender: Any?) {
        _ = copyActions().copy()
    }

    @objc func cut(_ sender: Any?) {
        _ = copyActions().cut()
    }

    /// The app's Duplicate menu item (Command-D) sends `duplicate:` to the first responder.
    @objc func duplicate(_ sender: Any?) {
        _ = copyActions().duplicate()
    }

    override func keyDown(with event: NSEvent) {
        // 53: Escape.
        if event.keyCode == 53, onEscape() { return }
        super.keyDown(with: event)
    }
}
#endif
