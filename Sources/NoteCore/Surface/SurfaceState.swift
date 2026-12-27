import Observation
import SwiftUI

/// Framework-owned state of one note surface that changes per frame: the live
/// viewport, the admission pump and the pointer interaction. Only the surface view
/// observes it; app-facing effects are applied here.
@MainActor
@Observable
final class SurfaceState<ID: Hashable & Sendable> {

    /// Quiet interval after the last viewport event before an interaction counts as
    /// ended: longer than the gap between a trackpad's scroll events, short enough that
    /// the binding follows soon after the user stops.
    static var interactionIdleInterval: Duration { .milliseconds(120) }

    /// Live viewport drawn by the surface.
    private(set) var viewport = Viewport()
    /// Bumped to request one more surface pass while admissions are pending.
    private(set) var admissionTick = 0
    /// Pointer interaction; read by the surface to draw overrides and decorations.
    private(set) var machine = InteractionMachine<ID>()
    /// The app's selection for content views (`isNoteSelected`).
    let selectionMirror = SelectionMirror<ID>()
    /// Ports declared by content views.
    let ports = PortRegistry<ID>()
    /// Slots declared by content views (Stage 3k).
    let slots = SlotRegistry<ID>()
    /// Live contents (LiveNode).
    let live = LiveCoordinator()
    /// The move the drag layer shows (Stage 3s DL-2): while it is the current move's, the
    /// Canvas leaves its contents to the layer.
    private(set) var liftShown: DragLiftKey<ID>?
    /// Drag regions declared by content views (Stage 3d T-5).
    let dragRegions = DragRegionRegistry<ID>()
    /// True from a pan or zoom event until the interaction latch ends.
    private(set) var isViewportMoving = false
    /// An input extension owns the input (N-INPUT-2): no interaction starts and the
    /// viewport stays still.
    @ObservationIgnored private(set) var isInputClaimed = false
    /// A two-finger pan or zoom is running (Stage 2l N-TWO-4): a pointer starts nothing.
    @ObservationIgnored private(set) var isViewportGestureActive = false
    /// Read-only (Stage 3b RO-1), set by `Note` from its configuration.
    @ObservationIgnored var isReadOnly = false
    /// The app's paste handling (`onNotePaste`), set by `Note`.
    @ObservationIgnored var pasteHandling: NotePasteHandling?
    /// The app's hold handling (`onNoteHold`), set by `Note` (SPEC, Holding Empty Space).
    @ObservationIgnored var holdHandler: (@MainActor (NoteHold) -> Void)?
    /// Whether nothing the user presses lies at a world point (no port, start area, content or
    /// connector), set by the surface for holds that start without a rectangle.
    @ObservationIgnored var isEmptyAt: @MainActor (CGPoint) -> Bool = { _ in false }
    /// UIKit may recognize a stationary hold before SwiftUI delivers the first drag update.
    /// Keep the touch origin independent of the short double-click pairing window.
    @ObservationIgnored private var pendingTouch: CGPoint?
    /// What began the hold under way, while one is (H-1).
    @ObservationIgnored private var activeHold: NoteHold?
    /// A hold is under way (H-1).
    var isHolding: Bool { activeHold != nil }
    /// The current press opened the long-press menu: its moves and release act on nothing
    /// and it is no tap. Reset when the next press begins.
    @ObservationIgnored var pressOpenedMenu = false
    /// The app's copy handling (`onNoteCopy`), set by `Note`.
    @ObservationIgnored var copyHandling: NoteCopyHandling<ID>?
    /// The selected present contents and connectors in data order, as Delete takes them
    /// (C-2); set by `Note`.
    @ObservationIgnored var presentSelection: (Set<ID>) -> [ID] = { _ in [] }
    /// The current press on a content was held for its menu (SPEC, Copy): its release is no
    /// tap; it still moves the content if the finger moves. Reset when the next press begins.
    @ObservationIgnored var pressHeldForMenu = false
    /// The user may pan and zoom (Stage 3c V-6), set by `Note` from its configuration.
    @ObservationIgnored var allowsPan = true
    @ObservationIgnored var allowsZoom = true
    /// The note's size in points, set by the surface (Stage 3c V-1).
    @ObservationIgnored var surfaceSize: CGSize = .zero
    /// The running viewport animation (Stage 3c V-3).
    @ObservationIgnored private var viewportAnimation: Task<Void, Never>?
    /// Contents moving to the app's frames (Stage 3l). Written while the note's body runs, so
    /// it is not observed; `frameMotionTick` redraws the surface.
    @ObservationIgnored private(set) var frameMotion: FrameMotion<ID>?
    private(set) var frameMotionTick = 0
    @ObservationIgnored private var frameMotionTimer: Timer?
    /// The value the app's last frames came with (M-1); nil before the first.
    @ObservationIgnored var frameMotionValue: AnyHashable?
    /// Where an operation left its contents and how fast, until the app's next frames (M-2).
    @ObservationIgnored private var leftFrames: [ID: CGRect] = [:]
    @ObservationIgnored private var leftVelocity: CGVector = .zero
    @ObservationIgnored private var leftAt = ContinuousClock.now
    /// The pointer's last moments, in world points.
    @ObservationIgnored private var pointerTrail: [(point: CGPoint, time: ContinuousClock.Instant)] = []

    /// App binding written once when a viewport interaction ends.
    @ObservationIgnored var viewportBinding: Binding<Viewport>?
    /// App selection; written by taps and at the end of a rectangle selection.
    @ObservationIgnored var selectionBinding: Binding<Set<ID>>?
    /// App editing binding; written when a double click starts editing and when editing ends.
    @ObservationIgnored var editingBinding: Binding<ID?>?
    @ObservationIgnored var tapHandler: ((NoteTap<ID>) -> Void)?
    /// The content-local point of the double click or tap that started editing
    /// `editingStart.id`, and its count (Stage 3o TT-1).
    @ObservationIgnored private(set) var editingStart: (id: ID, point: CGPoint, count: Int)?
    /// Raised when the edited content's text input goes away while it stays edited: the host
    /// takes the keys (Stage 3o TT-6).
    private(set) var keysRevision = 0

    func returnKeys() { keysRevision &+= 1 }

    /// The system's count of the latest press on the note, wherever it landed (TT-2).
    @ObservationIgnored private(set) var lastPressCount = 1
    @ObservationIgnored var editHandler: ((NoteEdit<ID>) -> Void)?
    /// Whether Shift or Command was held at the last press the host reported (Stage 3g G-4).
    @ObservationIgnored var pressIsAdditive = false
    /// Connections the rule refused at the end of a draft (Stage 3e CN-4).
    @ObservationIgnored var rejectionHandler: ((NoteConnection<ID>) -> Void)?
    @ObservationIgnored var interactionHandler: ((NoteInteractionEvent<ID>) -> Void)?
    @ObservationIgnored private var viewportEndTask: Task<Void, Never>?
    /// The app's current frame of a content, set by `Note` from its index.
    @ObservationIgnored var frameOf: (ID) -> CGRect? = { _ in nil }
    /// The app's current rotation of a content in radians (Stage 3b RT-1).
    @ObservationIgnored var angleOf: (ID) -> CGFloat = { _ in 0 }
    /// The two halves of a press, the host's click count and the pointer gesture's press,
    /// arrive in either order (AppKit does not order a view's `mouseDown` against SwiftUI's
    /// gesture handling). Whichever arrives second pairs with the first.
    @ObservationIgnored private var pendingHostPress: (point: CGPoint, time: TimeInterval, clickCount: Int)?
    @ObservationIgnored private var pendingSurfacePress: (point: CGPoint, time: TimeInterval, doubleClick: @MainActor () -> Void)?
    /// Last auto-resize emitted per content, so a declined request is not repeated.
    /// The frame each was asked from and the frame asked for: a request is repeated only
    /// after the app's frame changes.
    @ObservationIgnored private var lastFit: [ID: (from: CGRect, to: CGRect)] = [:]

    /// Tolerance below which a reported size counts as the current size.
    static var fitTolerance: CGFloat { 0.5 }

    /// A content reported the size it needs (F-1, F-2).
    func reportFit(id: ID, size: CGSize) {
        // RO-1: a read-only note emits no edit, also no auto-resize.
        guard !isReadOnly else { return }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              let frame = frameOf(id) else { return }
        // Contents of an active drag or resize are re-measured after it commits.
        guard machine.overrides[id] == nil else { return }
        // Differences within the tolerance are layout rounding (for example an editor
        // measured under a zoom); such a dimension keeps the frame's value.
        let widthChanged = abs(size.width - frame.width) >= Self.fitTolerance
        let heightChanged = abs(size.height - frame.height) >= Self.fitTolerance
        guard widthChanged || heightChanged else {
            lastFit[id] = nil
            return
        }
        let target = CGRect(
            origin: frame.origin,
            size: CGSize(width: widthChanged ? size.width : frame.width, height: heightChanged ? size.height : frame.height)
        )
        if let last = lastFit[id], last.from == frame, last.to == target { return }
        lastFit[id] = (frame, target)
        editHandler?(.autoResize(NoteFrameChange(id: id, before: frame, after: target)))
    }


    /// The frames held contents need at the app's frames (Stage 3k S-2), set by `Note`.
    @ObservationIgnored var neededSlotFrames: () -> [(id: ID, parent: ID, frame: CGRect, needed: CGRect)] = { [] }
    /// The frame each held content was asked from and for, so a declined report is not
    /// repeated (S-3).
    @ObservationIgnored private var lastSlotFit: [ID: (from: CGRect, to: CGRect)] = [:]

    func declareSlots(_ id: ID, slots list: [NoteSlot], size: CGSize) {
        if slots.declare(id, slots: list, size: size) { scheduleSlotFit() }
    }

    /// A comparison of held contents is due.
    @ObservationIgnored private var isSlotFitScheduled = false

    /// S-3: compares held contents once after the current update, whatever asked for it: the
    /// note's body (which runs for every change of the app's data) and slot declarations. A
    /// change handler would not do: SwiftUI drops one that fires twice in a frame, and with it
    /// the comparison that puts a content right.
    func scheduleSlotFit() {
        guard !isSlotFitScheduled else { return }
        isSlotFitScheduled = true
        // The next turn of the run loop, in every mode: also while a drag or a menu tracks
        // events, when a task on the main actor may wait until it ends.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isSlotFitScheduled = false
                self.fitSlots()
            }
        }
    }

    /// S-2, S-3: reports the frames held contents need and do not have. Called outside view
    /// updates.
    func fitSlots() {
        guard !isReadOnly else { return }
        let needed = neededSlotFrames()
        if needed.isEmpty {
            if !lastSlotFit.isEmpty { lastSlotFit = [:] }
            return
        }
        let overrides = machine.overrides
        var changes: [NoteFrameChange<ID>] = []
        var asked: [ID: (from: CGRect, to: CGRect)] = [:]
        for item in needed where overrides[item.id] == nil && overrides[item.parent] == nil {
            let tolerance = Self.fitTolerance
            let fits = abs(item.frame.minX - item.needed.minX) < tolerance && abs(item.frame.minY - item.needed.minY) < tolerance
                && abs(item.frame.width - item.needed.width) < tolerance && abs(item.frame.height - item.needed.height) < tolerance
            guard !fits else { continue }
            asked[item.id] = (item.frame, item.needed)
            if let last = lastSlotFit[item.id], last.from == item.frame, last.to == item.needed { continue }
            changes.append(NoteFrameChange(id: item.id, before: item.frame, after: item.needed))
        }
        lastSlotFit = asked
        if !changes.isEmpty { editHandler?(.fitSlots(changes)) }
    }

    /// The host's click count of a press at `point` (surface space). A press the pointer
    /// gesture never sees (one on a live editor) stays unpaired and is dropped by the
    /// next press elsewhere or after the pairing window.
    func recordPress(clickCount: Int, at point: CGPoint) {
        #if os(iOS)
        pendingTouch = point
        pressOpenedMenu = false
        #endif
        let now = ProcessInfo.processInfo.systemUptime
        lastPressCount = clickCount
        if let surface = pendingSurfacePress, Self.samePress(surface.point, surface.time, point, now) {
            pendingSurfacePress = nil
            if clickCount == 2 { surface.doubleClick() }
            return
        }
        pendingSurfacePress = nil
        pendingHostPress = (point, now, clickCount)
    }

    /// The pointer gesture pressed the surface at `point`; `doubleClick` handles the press
    /// as a double click if the host reports it as the second click of one.
    func surfacePressed(at point: CGPoint, doubleClick: @escaping @MainActor () -> Void) {
        pendingTouch = nil
        let now = ProcessInfo.processInfo.systemUptime
        if let host = pendingHostPress, Self.samePress(host.point, host.time, point, now) {
            pendingHostPress = nil
            if host.clickCount == 2 { doubleClick() }
            return
        }
        pendingHostPress = nil
        pendingSurfacePress = (point, now, doubleClick)
    }

    /// Both halves of one press are handled within one event dispatch at the same point;
    /// the window only bounds how long an unpaired half can be mistaken for a later one.
    private static func samePress(_ a: CGPoint, _ aTime: TimeInterval, _ b: CGPoint, _ bTime: TimeInterval) -> Bool {
        abs(bTime - aTime) < 0.25 && abs(a.x - b.x) <= 1.5 && abs(a.y - b.y) <= 1.5
    }

    var selection: Set<ID> { selectionBinding?.wrappedValue ?? [] }
    var editing: ID? { editingBinding?.wrappedValue ?? nil }

    // MARK: - Viewport

    /// A user pan (scroll, two fingers): stops a running animation where it is (V-3).
    func pan(by delta: CGSize) {
        guard !isInputClaimed, allowsPan else { return }
        stopViewportAnimation()
        viewport = viewport.panned(by: delta)
        noteViewportInteraction()
    }

    /// A user zoom (magnify, pinch): stops a running animation where it is (V-3).
    func zoom(by factor: CGFloat, anchor: CGPoint, limits: ClosedRange<CGFloat>) {
        guard factor.isFinite, factor > 0, !isInputClaimed, allowsZoom else { return }
        stopViewportAnimation()
        viewport = viewport.zoomed(by: factor, anchor: anchor, limits: limits)
        noteViewportInteraction()
    }

    /// A command from the app (V-1, V-3): at once, or animated from the current viewport.
    /// It replaces a running animation.
    func moveViewport(to target: Viewport, animation: NoteViewportAnimation?) {
        stopViewportAnimation()
        guard let animation, animation.duration > 0, target != viewport else {
            if target != viewport {
                viewport = target
                noteViewportInteraction()
            }
            return
        }
        let start = viewport
        let began = ContinuousClock.now
        noteViewportInteraction()
        viewportAnimation = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                let elapsed = ContinuousClock.now - began
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                let progress = animation.progress(at: seconds)
                self.viewport = NoteViewportAnimation.interpolate(start, target, progress: progress)
                self.noteViewportInteraction()
                if progress >= 1 {
                    self.viewportAnimation = nil
                    return
                }
            }
        }
    }

    // MARK: - Frame motion

    /// Where contents are drawn now, given the app's frames.
    func motionFrames(_ target: (ID) -> CGRect?) -> [ID: CGRect] {
        guard let frameMotion else { return [:] }
        var result: [ID: CGRect] = [:]
        for id in frameMotion.start.keys {
            if let target = target(id), let place = frameMotion.place(id, target: target) { result[id] = place.frame }
        }
        return result
    }

    /// Where the contents with these frames were last drawn and how fast they go: on their
    /// way, where an operation left them, or at rest.
    func drawnStarts(_ frames: [ID: CGRect]) -> [ID: FrameMotion<ID>.Start] {
        // An operation the app did not take over is drawn at the app's frames by then.
        let isLeft = ContinuousClock.now - leftAt < .milliseconds(250)
        return frames.reduce(into: [:]) { result, item in
            let (id, frame) = item
            if isLeft, let left = leftFrames[id] {
                result[id] = .init(frame: left, velocity: leftVelocity)
            } else if let place = frameMotion?.place(id, target: frame) {
                result[id] = .init(frame: place.frame, velocity: place.velocity)
            } else {
                result[id] = .init(frame: frame)
            }
        }
    }

    /// The app's frames were taken over.
    func clearLeftFrames() {
        leftFrames = [:]
    }

    /// M-1, M-2: the contents go from `start` to the app's frames. Another start replaces a
    /// running one, from where its contents are and at their speed.
    func startFrameMotion(from start: [ID: FrameMotion<ID>.Start], to target: (ID) -> CGRect?, animation: NoteFrameAnimation) {
        stopFrameMotion()
        guard !start.isEmpty, animation.duration > 0 else { return }
        let motion = FrameMotion(animation: animation, start: start)
        let end = motion.end(target)
        guard end > 0 else { return }
        frameMotion = motion
        let began = ContinuousClock.now
        // A timer in every run loop mode: a motion goes on while a menu or a drag tracks
        // events, when a task on the main actor may wait until it ends.
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.advanceFrameMotion(since: began, until: end) }
        }
        RunLoop.main.add(timer, forMode: .common)
        frameMotionTimer = timer
    }

    private func advanceFrameMotion(since began: ContinuousClock.Instant, until end: Double) {
        let elapsed = ContinuousClock.now - began
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        frameMotion?.time = seconds
        if seconds >= end { stopFrameMotion() }
        frameMotionTick &+= 1
    }

    /// How fast the pointer went when it was released, at most `limit` world points a second;
    /// none when it had stopped.
    private func releaseVelocity(limit: CGFloat = 2500) -> CGVector {
        let now = ContinuousClock.now
        let recent = pointerTrail.filter { now - $0.time < .milliseconds(80) }
        guard let first = recent.first, let last = recent.last else { return .zero }
        let span = last.time - first.time
        let seconds = CGFloat(Double(span.components.seconds) + Double(span.components.attoseconds) / 1e18)
        guard seconds > 0.008 else { return .zero }
        let velocity = CGVector(dx: (last.point.x - first.point.x) / seconds, dy: (last.point.y - first.point.y) / seconds)
        let speed = hypot(velocity.dx, velocity.dy)
        guard speed > limit else { return velocity }
        return CGVector(dx: velocity.dx / speed * limit, dy: velocity.dy / speed * limit)
    }

    private func stopFrameMotion() {
        frameMotionTimer?.invalidate()
        frameMotionTimer = nil
        frameMotion = nil
    }

    private func stopViewportAnimation() {
        viewportAnimation?.cancel()
        viewportAnimation = nil
    }

    /// Adopts a viewport supplied by the app. Returns false, without changing
    /// anything, when the viewport is invalid.
    @discardableResult
    func adopt(_ external: Viewport, limits: ClosedRange<CGFloat>) -> Bool {
        guard external.isValid else { return false }
        var clamped = external
        clamped.zoom = min(max(external.zoom, limits.lowerBound), limits.upperBound)
        if clamped != viewport {
            // The app set its binding: that replaces a running animation (V-3).
            stopViewportAnimation()
            viewport = clamped
        }
        return true
    }

    func requestAdmissionPass() {
        admissionTick &+= 1
    }

    // MARK: - Pointer interaction

    func pressContent(
        _ id: ID,
        additive: Bool,
        at point: CGPoint,
        startsDrag: Bool = true,
        framesInDataOrder: (Set<ID>) -> [(id: ID, frame: CGRect)],
        hierarchy: ([(id: ID, frame: CGRect)]) -> InteractionMachine<ID>.Hierarchy = { start in .init(roots: start.map(\.id)) },
        snap: InteractionMachine<ID>.Snap? = nil,
        routesBetween: (Set<ID>) -> [InteractionMachine<ID>.Route] = { _ in [] }
    ) {
        apply(machine.pressContent(
            id, additive: additive, at: point, selection: selection, editing: editing,
            startsDrag: startsDrag && !isReadOnly,
            framesInDataOrder: framesInDataOrder, hierarchy: hierarchy, snap: snap, routesBetween: routesBetween
        ))
    }

    func pressHandle(_ id: ID, handle: ResizeHandle, at point: CGPoint, frame: CGRect, rule: NoteResizeRule, angle: CGFloat = 0, grid: CGFloat? = nil) {
        guard !isReadOnly else { return }
        apply(machine.pressHandle(id, handle: handle, at: point, frame: frame, rule: rule, editing: editing, angle: angle, grid: grid))
    }

    func pressEmpty(additive: Bool, at point: CGPoint) {
        apply(machine.pressEmpty(additive: additive, at: point, editing: editing))
    }

    func pressPort(_ source: NoteEndpoint<ID>, at point: CGPoint, isConnectable: Bool, declared: Bool = false) {
        guard !isReadOnly else { return }
        apply(machine.pressPort(source, at: point, isConnectable: isConnectable, declared: declared, selection: selection, editing: editing))
    }

    // MARK: - App-driven connection drafts (Stage 3e CN-3)

    func beginConnection(_ source: NoteEndpoint<ID>, at point: CGPoint, isConnectable: Bool) -> Bool {
        guard !isReadOnly else { return false }
        apply(machine.beginConnection(source, at: point, isConnectable: isConnectable, editing: editing))
        return machine.isAppConnection
    }

    func moveConnection(to point: CGPoint, connectTarget: (NoteEndpoint<ID>, CGPoint) -> InteractionMachine<ID>.ConnectTarget?) -> Bool {
        machine.moveConnection(to: point, connectTarget: connectTarget)
    }

    func endConnection(isPresent: (ID) -> Bool) -> Bool {
        guard let effects = machine.endConnection(isPresent: isPresent) else { return false }
        apply(effects)
        return true
    }

    func cancelConnection() -> Bool {
        guard machine.isAppConnection else { return false }
        cancelInteraction()
        return true
    }

    func pressConnector(_ id: ID, additive: Bool) {
        apply(machine.pressConnector(id, additive: additive, selection: selection, editing: editing))
    }

    func movePointer(
        to point: CGPoint,
        contents: (CGRect) -> Set<ID>,
        connectTarget: (NoteEndpoint<ID>, CGPoint) -> InteractionMachine<ID>.ConnectTarget?
    ) {
        machine.move(to: point, contents: contents, connectTarget: connectTarget)
        recordPointer(point)
    }

    private func recordPointer(_ point: CGPoint) {
        let now = ContinuousClock.now
        pointerTrail.removeAll { now - $0.time > .milliseconds(200) }
        pointerTrail.append((point, now))
    }

    func releasePointer(isPresent: (ID) -> Bool, dropTarget: ((ID, CGRect) -> InteractionMachine<ID>.DropTarget)? = nil) {
        apply(machine.release(selection: selection, isPresent: isPresent, dropTarget: dropTarget))
    }

    /// Double click: reported to the app; an editable content starts being edited.
    ///
    /// The second click is also a press of the pointer gesture, and SwiftUI may end the
    /// double-click gesture before that press is released. A press that has not moved is
    /// released here first, so the result does not depend on the order; the later
    /// release of the pointer gesture then finds the machine idle.
    func doubleClick(_ target: NoteTap<ID>.Target, at world: CGPoint, isEditable: Bool, isPresent: (ID) -> Bool) {
        if machine.isUnmovedDrag {
            apply(machine.release(selection: selection, isPresent: isPresent))
        }
        if case .content(let id) = target {
            let effects = machine.doubleClick(id, isEditable: isEditable && !isReadOnly, selection: selection, editing: editing)
            if effects.contains(.setEditing(id)), let frame = frameOf(id) {
                // In the content's own (unrotated) space.
                let local = RotatedFrame(frame, angle: angleOf(id)).toLocal(world)
                editingStart = (id, CGPoint(x: local.x - frame.minX, y: local.y - frame.minY), 2)
            }
            apply(effects)
        }
        tapHandler?(NoteTap(target: target, location: world, count: 2))
    }

    /// A press released without moving (Stage 3d T-1).
    func tap(_ target: NoteTap<ID>.Target, at world: CGPoint) {
        tapHandler?(NoteTap(target: target, location: world, count: 1))
    }

    /// After a tap's release, on a content a tap edits (Stage 3o TT-1): unless the tap added to
    /// or removed from the selection, the content becomes the edited and only selected one,
    /// started at the tap's point.
    func tapEdit(_ target: NoteTap<ID>.Target, at world: CGPoint) {
        guard case .content(let id) = target, !isReadOnly else { return }
        let effects = machine.tapEdit(id, isAdditive: pressIsAdditive, selection: selection, editing: editing)
        if effects.contains(.setEditing(id)), let frame = frameOf(id) {
            let local = RotatedFrame(frame, angle: angleOf(id)).toLocal(world)
            editingStart = (id, CGPoint(x: local.x - frame.minX, y: local.y - frame.minY), 1)
        }
        apply(effects)
    }

    /// Delete key on the surface. Returns true when it produced an edit.
    @discardableResult
    func deleteSelection(presentInDataOrder: (Set<ID>) -> [ID]) -> Bool {
        guard !isReadOnly else { return false }
        let effects = machine.deleteSelection(selection: selection, editing: editing, presentInDataOrder: presentInDataOrder)
        apply(effects)
        return !effects.isEmpty
    }

    /// Whether the paste action is the note's now (P-1): the app handles pastes and can paste,
    /// the note is idle, not editing and not read-only.
    func canPaste() -> Bool {
        guard let pasteHandling, !isReadOnly, machine.acceptsPaste(editing: editing) else { return false }
        return pasteHandling.canPaste()
    }

    /// The paste action reached the surface: the app pastes when `canPaste()` holds (P-1),
    /// given the world point of `screenPoint`, the place the paste was asked at, or nil (P-3).
    /// NoteCore emits no edit (P-2). Returns whether the app was called.
    func paste(at screenPoint: CGPoint?) -> Bool {
        guard canPaste(), let pasteHandling else { return false }
        pasteHandling.perform(screenPoint.map { viewport.screenToWorld($0) })
        return true
    }

    /// A press was held (SPEC, Paste and Copy, the long-press menu). On empty space, when the
    /// paste menu may open (nothing edited, not read-only, the input not claimed, no viewport
    /// gesture, the app can paste), the rectangle is cancelled without a selection, the press's
    /// release is no tap, and `.paste` is returned. On a content the press selected, when the
    /// selection can be copied (C-6), its release is no tap and `.selection` is returned; the
    /// press goes on. Otherwise nothing changes.
    func menuPress(at screenPoint: CGPoint) -> NoteHeldMenu? {
        guard !isInputClaimed, !isViewportGestureActive else { return nil }
        // A stationary touch can still be awaiting its first surface update.
        if beginHold(at: pendingTouch ?? screenPoint, fromPress: true) { return .hold }
        if machine.isRectangle {
            guard editing == nil, !isReadOnly, let pasteHandling, pasteHandling.canPaste() else { return nil }
            cancelInteraction()
            pressOpenedMenu = true
            return .paste
        }
        // The press is still under way; the menu's actions are checked again when it opens.
        guard machine.isPointerDragOnContent, copyTargets(duringPress: true) != nil else { return nil }
        pressHeldForMenu = true
        return .selection
    }

    // MARK: - Holding empty space (SPEC, Holding Empty Space)

    /// Begins a hold at a point in the surface's space when the app takes holds, nothing is
    /// edited, the note is not read-only, the input is not claimed and no viewport gesture runs:
    /// cancel an existing rectangle without selecting, or hit-test an idle secondary press
    /// or a touch awaiting its first drag update. A held press consumes its own release.
    func beginHold(at screenPoint: CGPoint, fromPress: Bool, isPointer: Bool = false) -> Bool {
        guard let holdHandler, !isHolding, editing == nil, !isReadOnly, !isInputClaimed, !isViewportGestureActive else { return false }
        let world = viewport.screenToWorld(screenPoint)
        if fromPress && machine.isRectangle {
            cancelInteraction()
        } else {
            guard !fromPress || pendingTouch != nil, machine.mode == .idle, isEmptyAt(world) else { return false }
        }
        // UIKit can deliver a delayed surface drag even after the button is up.
        if fromPress || isPointer {
            pendingTouch = nil
            pressOpenedMenu = true
        }
        let source: NoteHold.Source = fromPress ? .press : .secondaryClick
        let hold = NoteHold(phase: .began, source: source, location: screenPoint, worldLocation: world, isPointer: isPointer)
        activeHold = hold
        holdHandler(hold)
        return true
    }

    /// Reports a later phase of the hold under way; nothing when none is (H-1).
    func continueHold(_ phase: NoteHold.Phase, at screenPoint: CGPoint) {
        guard let hold = activeHold, phase != .began else { return }
        if phase == .ended || phase == .cancelled { activeHold = nil }
        holdHandler?(NoteHold(phase: phase, source: hold.source, location: screenPoint,
                              worldLocation: viewport.screenToWorld(screenPoint), isPointer: hold.isPointer))
    }

    // MARK: - Copy (SPEC, Copy)

    /// What copy, cut and duplicate act on now (C-1, C-2): the selected present contents and
    /// connectors, when the app handles copies, the note is idle (or, `duringPress`, a press
    /// is held for its menu) and the app can copy them.
    private func copyTargets(duringPress: Bool = false) -> [ID]? {
        guard let copyHandling, duringPress || machine.acceptsCopy else { return nil }
        let ids = presentSelection(selection)
        guard !ids.isEmpty, copyHandling.canCopy(ids) else { return nil }
        return ids
    }

    /// Whether the copy action is the note's now (C-1); also while read-only (C-3).
    func canCopy() -> Bool {
        copyTargets() != nil
    }

    /// Whether the cut action is the note's now (C-1, C-3).
    func canCut() -> Bool {
        !isReadOnly && copyTargets() != nil
    }

    /// Whether the duplicate action is the note's now (C-1, C-3, C-5).
    func canDuplicate() -> Bool {
        !isReadOnly && copyHandling?.duplicate != nil && copyTargets() != nil
    }

    /// The copy action: the app copies the selection. True when it did.
    func copySelection() -> Bool {
        guard let ids = copyTargets(), let copyHandling else { return false }
        return copyHandling.copy(ids)
    }

    /// The cut action (C-4): the app copies the selection and, only when it did, the note
    /// deletes it in one edit, as Delete does. True when it was cut.
    func cutSelection() -> Bool {
        guard !isReadOnly, let ids = copyTargets(), let copyHandling, copyHandling.copy(ids) else { return false }
        apply(machine.cut(ids, editing: editing))
        return true
    }

    /// The duplicate action (C-5): the app duplicates the selection; the note emits nothing.
    func duplicateSelection() -> Bool {
        guard !isReadOnly, let ids = copyTargets(), let duplicate = copyHandling?.duplicate else { return false }
        duplicate(ids)
        return true
    }

    /// Escape while editing. Returns whether editing ended.
    @discardableResult
    func endEditing() -> Bool {
        guard editing != nil else { return false }
        editingBinding?.wrappedValue = nil
        return true
    }

    func editingChanged(to editing: ID?) {
        if editingStart?.id != editing {
            editingStart = nil
        }
        apply(machine.editingChanged(to: editing))
    }

    func cancelInteraction() {
        apply(machine.cancel())
    }

    // MARK: - App-driven moves (Stage 3m)

    func beginMove(
        _ start: [(id: ID, frame: CGRect)], at point: CGPoint,
        hierarchy: InteractionMachine<ID>.Hierarchy, snap: InteractionMachine<ID>.Snap?, routes: [InteractionMachine<ID>.Route]
    ) -> Bool {
        guard !isReadOnly, machine.mode == .idle else { return false }
        apply(machine.beginMove(start, at: point, editing: editing, hierarchy: hierarchy, snap: snap, routes: routes))
        pointerTrail = []
        return machine.isAppMove
    }

    func moveMove(to point: CGPoint) -> Bool {
        guard machine.moveMove(to: point) else { return false }
        recordPointer(point)
        return true
    }

    func endMove(dropTarget: ((ID, CGRect) -> InteractionMachine<ID>.DropTarget)?) -> Bool {
        guard let effects = machine.endMove(dropTarget: dropTarget) else { return false }
        apply(effects)
        return true
    }

    func cancelMove() -> Bool {
        guard machine.isAppMove else { return false }
        cancelInteraction()
        return true
    }

    /// Cancels an interaction the pointer started; the app's draft or move is not the
    /// pointer's (Stage 3e CN-3, Stage 3m AM-1).
    func cancelPointerInteraction() {
        guard !machine.isAppDriven else { return }
        cancelInteraction()
    }

    /// An input extension claimed or released the input (N-INPUT-2). A claim cancels the
    /// running interaction without an edit (S-5).
    func setInputClaimed(_ claimed: Bool) {
        isInputClaimed = claimed
        // A claim takes the pointer's input; the app's draft is not pointer input (CN-3),
        // so a Pencil stroke can drive one.
        if claimed { cancelPointerInteraction() }
    }

    /// A two-finger viewport gesture began or ended. Beginning cancels the interaction the
    /// first finger started, without an edit (N-TWO-4).
    func setViewportGesture(_ active: Bool) {
        isViewportGestureActive = active
        if active { cancelPointerInteraction() }
    }

    func appDataChanged(
        frame: (ID) -> CGRect?, joints: (ID) -> [NoteJoint]? = { _ in nil },
        hierarchy: InteractionMachine<ID>.HierarchyProbe? = nil
    ) {
        if case .idle = machine.mode { return }
        apply(machine.appDataChanged(frame: frame, joints: joints, hierarchy: hierarchy))
    }

    func pressJoint(_ id: ID, index: Int, insert: Bool, at point: CGPoint, joints: [NoteJoint]) {
        guard !isReadOnly else { return }
        apply(machine.pressJoint(id, index: index, insert: insert, at: point, joints: joints, editing: editing))
    }

    /// Double click on a joint handle: a press that has not moved is released first (as
    /// for contents), then the joint is removed with one edit.
    func removeJoint(_ id: ID, index: Int, joints: [NoteJoint], isPresent: (ID) -> Bool) {
        guard !isReadOnly else { return }
        if machine.isUnmovedDrag {
            apply(machine.release(selection: selection, isPresent: isPresent))
        }
        apply(machine.removeJoint(id, index: index, joints: joints))
    }

    /// Cancels pending work and any active interaction. Called when the surface disappears.
    /// The drag layer drew the move `key` (Stage 3s DL-2).
    func showLift(_ key: DragLiftKey<ID>) {
        if liftShown != key { liftShown = key }
    }

    /// The drag layer no longer draws the move `key`: the Canvas draws it again.
    func hideLift(_ key: DragLiftKey<ID>) {
        if liftShown == key { liftShown = nil }
    }

    func shutdown() {
        stopViewportAnimation()
        stopFrameMotion()
        viewportEndTask?.cancel()
        viewportEndTask = nil
        // The cancelled task would have ended the viewport interaction; a surface that
        // appears again must not defer poster writes forever (L-5). The motion ends
        // without writing the binding (Stage 3f D-2: it may be another document's now).
        if isViewportMoving {
            isViewportMoving = false
            interactionHandler?(.ended(.viewport, committed: false))
        }
        cancelInteraction()
    }

    private func apply(_ effects: [InteractionMachine<ID>.Effect]) {
        for effect in effects {
            switch effect {
            case .select(let ids):
                selectionBinding?.wrappedValue = ids
            case .setEditing(let id):
                editingBinding?.wrappedValue = id
            case .edit(let edit):
                switch edit {
                case .move, .resize:
                    for change in edit.changes { leftFrames[change.id] = change.after }
                    leftAt = .now
                    if case .move = edit { leftVelocity = releaseVelocity() } else { leftVelocity = .zero }
                    pointerTrail = []
                default:
                    break
                }
                editHandler?(edit)
            case .event(let event):
                interactionHandler?(event)
            case .reject(let connection):
                rejectionHandler?(connection)
            }
        }
    }

    private func noteViewportInteraction() {
        if !isViewportMoving {
            isViewportMoving = true
            interactionHandler?(.began(.viewport))
        }
        viewportEndTask?.cancel()
        viewportEndTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.interactionIdleInterval)
            } catch {
                return
            }
            // A latch whose sleep ended while the main actor was busy can be re-armed (and
            // cancelled) before it runs; the newer latch owns the motion's end (V-5).
            guard !Task.isCancelled else { return }
            self?.endViewportInteraction()
        }
    }

    private func endViewportInteraction() {
        viewportEndTask = nil
        // A running animation keeps the motion going (V-5).
        guard viewportAnimation == nil else { return }
        isViewportMoving = false
        interactionHandler?(.ended(.viewport, committed: true))
        guard let viewportBinding, viewportBinding.wrappedValue != viewport else { return }
        viewportBinding.wrappedValue = viewport
    }
}
