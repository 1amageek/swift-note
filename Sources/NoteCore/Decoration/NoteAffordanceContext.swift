import SwiftUI

/// What the note's affordance layer knows and can do (Stage 3i UI-2, UI-3). Points are in
/// the note's coordinates (`.noteSurface`): the affordance layer fills the note, so a view
/// placed with `.position(_:)` lands on them.
///
/// Keep an affordance's view while its drag runs (the context keeps listing what it
/// drives). SwiftUI keeps a view whose gesture runs until the gesture ends (observed on
/// macOS), so a hidden view's drag still ends normally; if a view goes away before its
/// drag ends, `noteAffordanceDrag` cancels the interaction and ignores the rest of it.
@MainActor
public struct NoteAffordanceContext<ID: Hashable & Sendable> {

    /// The only selected resizable content, or the content being resized.
    public struct Resizable {
        public let id: ID
        /// The unrotated frame on screen.
        public let frame: CGRect
        /// The rotation about the frame's center.
        public let rotation: Angle
        /// True while the content is edited (its live view takes input).
        public let isEdited: Bool

        /// The point of a handle on screen, rotated with the content; `inset` moves it
        /// toward the frame's center along both axes, in points.
        public func point(of handle: NoteResizeHandle, inset: CGFloat = 0) -> CGPoint {
            let anchor = handle.anchor
            let local = CGPoint(
                x: frame.minX + anchor.x * frame.width + (0.5 - anchor.x) * 2 * inset,
                y: frame.minY + anchor.y * frame.height + (0.5 - anchor.y) * 2 * inset
            )
            return RotatedFrame(frame, angle: CGFloat(rotation.radians)).toWorld(local)
        }
    }

    /// The only selected connector, or the one whose joint moves.
    public struct Connector {
        public let id: ID
        /// Its joints, in route order.
        public let joints: [CGPoint]
        /// Where a joint is inserted (index = the joint index it gets). During a joint
        /// drag these are the points of the route before the drag.
        public let inserts: [CGPoint]
    }

    /// A port that starts a connection.
    public struct Port {
        public let endpoint: NoteEndpoint<ID>
        public let point: CGPoint
    }

    public let selection: NoteSelectionContext<ID>
    /// False while the note is read-only or content interaction is suspended
    /// (`allowsContentInteraction`): then every begin fails, and affordances should not
    /// be shown. Begins also fail while an input extension claims the input.
    public let isEnabled: Bool
    public let resizable: Resizable?
    public let connector: Connector?
    /// The ports of the only selected connectable content, or of a draft's source.
    public let ports: [Port]
    /// `NoteConfiguration.handleSize`, in points.
    public let handleSize: CGFloat
    /// `NoteConfiguration.selectionColor`.
    public let color: Color
    public let resize: NoteResizeAction<ID>
    public let joint: NoteJointAction<ID>
    public let connect: NoteConnectAction<ID>
}

/// Resizes a content from an affordance (UI-3): the dragged handle's point follows the
/// pointer, the point across the frame stays; the content's rule, lock, rotation and the
/// note's snapping and read-only mode apply; the end reports one `.resize` edit.
@MainActor
public struct NoteResizeAction<ID: Hashable & Sendable> {
    let beginHandler: (ID, NoteResizeHandle, CGPoint) -> Bool
    let interaction: NoteAffordanceInteraction

    /// Starts resizing `id` by `handle` from `point`. False, doing nothing, while another
    /// interaction runs, or for an absent, locked or unresizable content, or a read-only
    /// note. A content being edited stops being edited first.
    @discardableResult
    public func begin(_ id: ID, handle: NoteResizeHandle, at point: CGPoint) -> Bool { beginHandler(id, handle, point) }
    public func update(to point: CGPoint) { interaction.update(point) }
    public func end() { interaction.end() }
    public func cancel() { interaction.cancel() }
}

/// Moves, inserts and removes joints of a connector from an affordance (UI-3, J-2..J-4).
@MainActor
public struct NoteJointAction<ID: Hashable & Sendable> {
    let beginHandler: (ID, Int, Bool, CGPoint) -> Bool
    let removeHandler: (ID, Int) -> Bool
    let interaction: NoteAffordanceInteraction

    /// Starts dragging joint `index` of `connector`, or with `insert` a new joint inserted
    /// at `index` (the route does not change until it moves).
    @discardableResult
    public func begin(_ connector: ID, index: Int, insert: Bool = false, at point: CGPoint) -> Bool {
        beginHandler(connector, index, insert, point)
    }
    public func update(to point: CGPoint) { interaction.update(point) }
    public func end() { interaction.end() }
    public func cancel() { interaction.cancel() }
    /// Removes joint `index` with one `.reroute` edit.
    @discardableResult
    public func remove(_ connector: ID, index: Int) -> Bool { removeHandler(connector, index) }
}

/// Drafts a connection from an affordance (UI-3): the user's draft (K-2, CN-2..CN-4).
@MainActor
public struct NoteConnectAction<ID: Hashable & Sendable> {
    let beginHandler: (NoteEndpoint<ID>, CGPoint) -> Bool
    let interaction: NoteAffordanceInteraction

    /// Starts a draft from `endpoint` (a connectable content's port). False while another
    /// interaction runs, for a content that is absent or not connectable, or in a
    /// read-only note.
    @discardableResult
    public func begin(from endpoint: NoteEndpoint<ID>, at point: CGPoint) -> Bool { beginHandler(endpoint, point) }
    public func update(to point: CGPoint) { interaction.update(point) }
    public func end() { interaction.end() }
    public func cancel() { interaction.cancel() }
}

/// The moves and the end of an affordance's interaction.
@MainActor
struct NoteAffordanceInteraction {
    let update: (CGPoint) -> Void
    let end: () -> Void
    let cancel: () -> Void
}

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    /// The note's coordinate space, the one of `NoteAffordanceContext` (Stage 3i).
    public static var noteSurface: NamedCoordinateSpace { .named(NoteSurfaceSpace.name) }
}

extension View {
    /// Drives an affordance's interaction from a drag in the note's coordinates: `begin`
    /// at the press (return false to ignore the drag), `update` on each move, `end` at the
    /// release, `cancel` when the system cancels the drag.
    public func noteAffordanceDrag(
        begin: @escaping @MainActor (CGPoint) -> Bool,
        update: @escaping @MainActor (CGPoint) -> Void,
        end: @escaping @MainActor () -> Void,
        cancel: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(NoteAffordanceDragModifier(begin: begin, update: update, end: end, cancel: cancel))
    }
}

private struct NoteAffordanceDragModifier: ViewModifier {
    let begin: @MainActor (CGPoint) -> Bool
    let update: @MainActor (CGPoint) -> Void
    let end: @MainActor () -> Void
    let cancel: @MainActor () -> Void

    @State private var isActive = false
    @State private var isIgnored = false
    @GestureState private var isPressed = false

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .noteSurface)
                    .updating($isPressed) { _, pressed, _ in pressed = true }
                    .onChanged { value in
                        if !isActive, !isIgnored {
                            if begin(value.startLocation) { isActive = true } else { isIgnored = true }
                        }
                        if isActive { update(value.location) }
                    }
                    .onEnded { value in
                        defer { isIgnored = false }
                        guard isActive else { return }
                        isActive = false
                        update(value.location)
                        end()
                    }
            )
            .onDisappear {
                // The view went away before its drag ended (on macOS SwiftUI ends the drag
                // first, so this does not run there): cancel, and ignore the rest of a drag
                // SwiftUI may keep delivering, so it cannot begin a second interaction.
                guard isActive else { return }
                isActive = false
                isIgnored = true
                cancel()
            }
            .onChange(of: isPressed) { wasPressed, pressed in
                guard wasPressed, !pressed else { return }
                // Cancelled instead of ended: `onEnded` never ran.
                Task { @MainActor in
                    isIgnored = false
                    guard isActive else { return }
                    isActive = false
                    cancel()
                }
            }
    }
}
