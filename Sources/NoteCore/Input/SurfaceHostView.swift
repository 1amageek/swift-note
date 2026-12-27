#if os(iOS)
import SwiftUI
import UIKit

/// iOS host view that turns two fingers into viewport input: they pan and zoom at once
/// (Stage 2l).
final class SurfaceHostView<Content: View>: UIView, UIGestureRecognizerDelegate, @MainActor UIEditMenuInteractionDelegate {

    var onPan: (@MainActor (CGSize) -> Void)?
    var onZoom: (@MainActor (CGFloat, CGPoint) -> Void)?
    /// A two-finger pan or zoom began (true) or ended (false).
    var onViewportGesture: (@MainActor (Bool) -> Void)?
    /// A press began: its tap count (2 for a double tap), its point, and whether Shift or
    /// Command was held (Stage 3g G-3, G-4).
    var onPress: (@MainActor (Int, CGPoint, Bool) -> Void)?
    /// The Delete key (G-1); true when the note handled it.
    var onDelete: (@MainActor () -> Bool)?
    /// The Escape key outside text input (G-2); true when the note handled it.
    var onEscape: (@MainActor () -> Bool)?
    /// Whether the paste action is the note's now (SPEC, Paste).
    var canPaste: (@MainActor () -> Bool)?
    /// The paste action reached the surface, with the point it was asked at (the long press
    /// that opened the menu) or nil; true when the app pasted.
    var onPaste: (@MainActor (CGPoint?) -> Bool)?
    /// A press was held: the menu it opens on release, if any (SPEC, Paste and Copy).
    var onMenuPress: (@MainActor (CGPoint) -> NoteHeldMenu?)?
    /// Holds on empty space (SPEC, Holding Empty Space). While the app takes them the long press
    /// is recognized after `NoteHold.duration`; otherwise after UIKit's.
    var holds = NoteHostHolds() {
        didSet {
            presses.holds = holds
            let duration = holds.isOffered() ? NoteHold.duration : NoteHold.systemPressDuration
            if menuPress.minimumPressDuration != duration { menuPress.minimumPressDuration = duration }
        }
    }
    /// Copy, cut and duplicate (SPEC, Copy).
    var copyActions = NoteHostCopyActions()
    /// What the held press opens, and the menu that is open.
    private var heldMenu: NoteHeldMenu?
    private(set) var openMenu: NoteHeldMenu?
    /// How far a finger held on a content may move and still open its menu, in points: the
    /// long press's own allowance (a farther move is a drag).
    static var menuSlop: CGFloat { PressObserver.menuSlop }
    private let presses = PressObserver()
    /// The fingers' long press that opens the menu with Paste (SPEC, Paste, P-4).
    let menuPress = UILongPressGestureRecognizer()
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)
    /// The held press that will open the menu when it is released.
    private var heldMenuPoint: CGPoint?
    /// The point of the press whose menu is open: a paste from it lands there (P-3).
    private(set) var menuPoint: CGPoint?
    /// The last tap, for the double-tap distance (G-3).
    private var lastTap: CGPoint?
    let hosting: UIHostingController<Content>
    /// Screen-space drawing of input extensions above the surface (N-INPUT-1); it takes
    /// no touches.
    let overlayView = UIView()
    private var isEditing = false
    private var twoFingers = TwoFingerTracker()
    /// Whether the current gesture has had its first step (then the recognizers'
    /// accumulated translation and scale are not caught up again).
    private var gestureStarted = false
    private var pan: UIPanGestureRecognizer?
    private var pinch: UIPinchGestureRecognizer?

    init(rootView: Content) {
        hosting = UIHostingController(rootView: rootView)
        super.init(frame: .zero)
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: topAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        overlayView.isUserInteractionEnabled = false
        overlayView.backgroundColor = .clear
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlayView)
        NSLayoutConstraint.activate([
            overlayView.topAnchor.constraint(equalTo: topAnchor),
            overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingers(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        // Fingers only: a Pencil and a resting palm are not two fingers (N-TWO-5).
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.delegate = self
        addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleTwoFingers(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pinch.delegate = self
        addGestureRecognizer(pinch)
        self.pan = pan
        self.pinch = pinch
        presses.delegate = self
        presses.onBegan = { [weak self] touch, event in self?.pressBegan(touch, event) }
        addGestureRecognizer(presses)
        // Fingers only: a Pencil held still is the app's (P-4).
        menuPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        menuPress.cancelsTouchesInView = false
        menuPress.delaysTouchesEnded = false
        menuPress.addTarget(self, action: #selector(handleMenuPress(_:)))
        menuPress.delegate = self
        addGestureRecognizer(menuPress)
        addInteraction(editMenu)
    }

    // MARK: - The long-press menu (SPEC, Paste)

    /// Held: the note decides whether the menu opens (it then cancels the press's rectangle).
    /// Released: the menu opens at the press, the surface first responder, so the system's
    /// Paste is sent to it.
    @objc func handleMenuPress(_ gesture: UILongPressGestureRecognizer) {
        handleMenuPress(state: gesture.state, at: gesture.location(in: self))
    }

    func handleMenuPress(state: UIGestureRecognizer.State, at point: CGPoint) {
        switch state {
        case .began:
            heldMenu = onMenuPress?(point)
            heldMenuPoint = heldMenu == nil ? nil : point
        case .changed where heldMenu == .hold:
            holds.update(.moved, point)
        case .ended where heldMenu == .hold:
            heldMenu = nil
            heldMenuPoint = nil
            holds.update(.ended, point)
        case .cancelled where heldMenu == .hold, .failed where heldMenu == .hold:
            heldMenu = nil
            heldMenuPoint = nil
            holds.update(.cancelled, point)
        case .changed:
            // A finger held on a content that moves on drags it: no menu (SPEC, Copy).
            if heldMenu == .selection, let start = heldMenuPoint, hypot(point.x - start.x, point.y - start.y) > Self.menuSlop {
                heldMenuPoint = nil
            }
        case .ended:
            guard let start = heldMenuPoint, let menu = heldMenu else { return }
            heldMenuPoint = nil
            heldMenu = nil
            if menu == .selection {
                guard hypot(point.x - start.x, point.y - start.y) <= Self.menuSlop, copyActions.canCopy() else { return }
            } else {
                menuPoint = start
            }
            openMenu = menu
            if !isFirstResponder { becomeFirstResponder() }
            editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: start))
        case .cancelled, .failed:
            heldMenuPoint = nil
            heldMenu = nil
        default:
            break
        }
    }

    /// On empty space the menu keeps the system's Paste only (SPEC, Paste); on a content its
    /// Cut, Copy and Duplicate (SPEC, Copy).
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let kept: Set<Selector> = openMenu == .selection ? Self.selectionActions : [#selector(UIResponderStandardEditActions.paste(_:))]
        return UIMenu(children: Self.commands(suggestedActions, keeping: kept))
    }

    /// The system's commands for a content's menu.
    static var selectionActions: Set<Selector> {
        [
            #selector(UIResponderStandardEditActions.cut(_:)),
            #selector(UIResponderStandardEditActions.copy(_:)),
            #selector(UIResponderStandardEditActions.duplicate(_:)),
        ]
    }

    /// A dismissed menu forgets its point: a later paste has no place (P-3).
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration, animator: any UIEditMenuInteractionAnimating) {
        animator.addCompletion { [weak self] in
            self?.menuPoint = nil
            self?.openMenu = nil
        }
    }

    /// The system's commands among `elements` whose actions are `kept`, found inside their
    /// menus.
    static func commands(_ elements: [UIMenuElement], keeping kept: Set<Selector>) -> [UIMenuElement] {
        elements.flatMap { element -> [UIMenuElement] in
            if let command = element as? UICommand {
                return kept.contains(command.action) ? [command] : []
            }
            if let menu = element as? UIMenu { return commands(menu.children, keeping: kept) }
            return []
        }
    }

    // MARK: - Presses and keys (Stage 3g)

    /// Screen distance within which a second tap is a double tap (G-3): UIKit counts taps
    /// in time; the note also requires them at one place, as macOS does for clicks.
    static var doubleTapDistance: CGFloat { 44 }

    private func pressBegan(_ touch: UITouch, _ event: UIEvent?) {
        let point = touch.location(in: self)
        let count = Self.tapCount(touch.tapCount, at: point, previous: lastTap)
        lastTap = point
        // A new press forgets the menu's point (P-3).
        menuPoint = nil
        let flags = event?.modifierFlags ?? []
        onPress?(count, point, flags.contains(.shift) || flags.contains(.command))
        // Key commands are found from the first responder (G-1, G-2); a content's text
        // input keeps it while the content is edited.
        if !isEditing, !isFirstResponder { becomeFirstResponder() }
    }

    /// The tap count of a press: UIKit's count, reset to 1 when the press is farther than
    /// `doubleTapDistance` from the previous tap.
    static func tapCount(_ count: Int, at point: CGPoint, previous: CGPoint?) -> Int {
        guard count > 1, let previous else { return 1 }
        return hypot(point.x - previous.x, point.y - previous.y) <= doubleTapDistance ? count : 1
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        // While a content is edited, Delete belongs to its input; Escape still ends the
        // editing of a content without a text view (a text view's own Escape is found
        // first, from the first responder).
        // Built per query (on key events only); a generic class has no stored statics.
        let escape = Self.keyCommand(UIKeyCommand.inputEscape, #selector(escapeKey))
        guard !isEditing else { return [escape] }
        // Command-D duplicates (SPEC, Copy); Command-C, X and V are the system's own.
        let duplicate = UIKeyCommand(input: "d", modifierFlags: .command, action: #selector(UIResponderStandardEditActions.duplicate(_:)))
        return [Self.keyCommand("\u{8}", #selector(deleteKey)), Self.keyCommand("\u{7F}", #selector(deleteKey)), escape, duplicate]
    }

    private static func keyCommand(_ input: String, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    /// The paste action (Command-V on a hardware keyboard) is the note's only while it can
    /// paste; otherwise it goes on up the responder chain (SPEC, Paste).
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(UIResponderStandardEditActions.paste(_:)) { return canPaste?() ?? false }
        // Copy, cut and duplicate only while the surface itself has the keys: a text input
        // inside an edited content that cannot copy (nothing selected) must not pass the
        // action on to the note (SPEC, Copy, C-1).
        switch action {
        case #selector(UIResponderStandardEditActions.copy(_:)): return isFirstResponder && copyActions.canCopy()
        case #selector(UIResponderStandardEditActions.cut(_:)): return isFirstResponder && copyActions.canCut()
        case #selector(UIResponderStandardEditActions.duplicate(_:)): return isFirstResponder && copyActions.canDuplicate()
        default: return super.canPerformAction(action, withSender: sender)
        }
    }

    override func copy(_ sender: Any?) {
        _ = copyActions.copy()
    }

    override func cut(_ sender: Any?) {
        _ = copyActions.cut()
    }

    override func duplicate(_ sender: Any?) {
        _ = copyActions.duplicate()
    }

    /// A paste from the long-press menu lands at its press; any other has no place (P-3).
    override func paste(_ sender: Any?) {
        let point = menuPoint
        menuPoint = nil
        _ = onPaste?(point)
    }

    @objc func deleteKey() {
        _ = onDelete?()
    }

    @objc func escapeKey() {
        _ = onEscape?()
    }

    /// The viewport recognizers do not take a touch that lands in a view inside a content
    /// that handles gestures itself, such as a scroll view or a map in an edited content
    /// (G-6); the press observer sees every touch.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === pan || gestureRecognizer === pinch else { return true }
        return !Self.landsInGestureHandlingContent(touch.view, hosting: hosting.view)
    }

    /// Whether `view` is, or is inside, a view below the hosting view that has gesture
    /// recognizers of its own (the hosting view's are SwiftUI's).
    static func landsInGestureHandlingContent(_ view: UIView?, hosting: UIView?) -> Bool {
        var current = view
        while let candidate = current, candidate !== hosting {
            if let recognizers = candidate.gestureRecognizers, !recognizers.isEmpty { return true }
            current = candidate.superview
        }
        return false
    }

    /// The pan and the pinch recognize together: either starts the gesture (N-TWO-3).
    /// They also recognize alongside the other recognizers of the surface: SwiftUI's
    /// responder recognizer, which begins as the first finger lands, and an input
    /// extension's (Ink's, when one finger draws). Either would otherwise keep the second
    /// finger from ever starting them; the interaction the first finger started is
    /// cancelled instead (N-TWO-4), and a drawing extension cancels its stroke itself.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // The press observer never recognizes; it only watches.
        if gestureRecognizer === presses { return true }
        // The long press watches a press the surface's gesture already handles.
        if gestureRecognizer === menuPress { return true }
        let ours: [UIGestureRecognizer?] = [pan, pinch]
        guard ours.contains(where: { $0 === gestureRecognizer }) else { return false }
        guard let view = other.view else { return false }
        return view.isDescendant(of: self)
    }

    /// Ends text editing inside this host when editing ends; the host then takes the
    /// keys again (G-1, G-2).
    func setEditing(_ editing: Bool) {
        defer { isEditing = editing }
        guard isEditing, !editing else { return }
        endEditing(true)
        if window != nil { becomeFirstResponder() }
    }

    private var keysRevision = 0

    /// Takes the keys from a text input inside this host when `revision` is new (Stage 3o
    /// TT-6): the edited content's text input went away, and its keys are the note's again.
    func takeKeys(revision: Int) {
        guard revision != keysRevision else { return }
        keysRevision = revision
        endEditing(true)
        if window != nil { becomeFirstResponder() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SurfaceHostView is created in code only")
    }

    /// Both recognizers call this; the fingers' positions, not each recognizer's own
    /// translation or scale, give one pan-then-zoom step (N-TWO-1, N-TWO-2).
    @objc private func handleTwoFingers(_ gesture: UIGestureRecognizer) {
        let active = [pan, pinch].compactMap { $0 }.first { recognizer in
            (recognizer.state == .began || recognizer.state == .changed) && recognizer.numberOfTouches == 2
        }
        guard let active else {
            twoFingers.reset()
            let running = [pan, pinch].contains { $0?.state == .began || $0?.state == .changed }
            if !running, gestureStarted {
                gestureStarted = false
                onViewportGesture?(false)
            }
            return
        }
        let a = active.location(ofTouch: 0, in: self), b = active.location(ofTouch: 1, in: self)
        let next: TwoFingerTracker.Step?
        if gestureStarted {
            next = twoFingers.update(a, b)
        } else {
            gestureStarted = true
            onViewportGesture?(true)
            // Catch up what the fingers did before the recognizers' thresholds (N-TWO-2).
            let translation = pan.map { $0.state == .began || $0.state == .changed ? $0.translation(in: self) : .zero } ?? .zero
            let scale = pinch.map { $0.state == .began || $0.state == .changed ? $0.scale : 1 } ?? 1
            next = twoFingers.begin(a, b, translation: CGSize(width: translation.x, height: translation.y), scale: scale)
        }
        guard let step = next else { return }
        if step.pan != .zero { onPan?(step.pan) }
        if step.zoom != 1 { onZoom?(step.zoom, step.anchor) }
    }
}
#endif
