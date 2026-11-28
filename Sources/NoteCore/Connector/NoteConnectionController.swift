import CoreGraphics
import Observation

/// Reads the note's connection draft and lets the app drive one (Stage 3e CN-3), for
/// example to draw a connector with the Pencil: begin where the stroke starts on a
/// content, move along it, and end where it lifts. The note resolves the target and
/// the rule as for the pointer, draws the draft, and reports the outcome as a pointer
/// draft's: a `.connect` edit, a rejection, or nothing (CN-4). All points are in world
/// coordinates.
///
/// ```swift
/// @State private var connections = NoteConnectionController<String>()
///
/// Note(selection: $selection) { ... }
///     .noteConnectionController(connections)
/// ```
@MainActor
@Observable
public final class NoteConnectionController<ID: Hashable & Sendable> {

    @ObservationIgnored private weak var state: SurfaceState<ID>?
    @ObservationIgnored private var targeting: ConnectionTargeting<ID>?
    @ObservationIgnored private var isPresent: (ID) -> Bool = { _ in false }

    public init() {}

    /// The active draft, the pointer's or the app's; nil when none is active or while
    /// the controller is not attached.
    public var draft: NoteConnectionDraft<ID>? {
        guard let state, case .connect(let connect) = state.machine.mode else { return nil }
        return NoteConnectionDraft(
            source: connect.source, location: connect.current, target: connect.target,
            isAccepted: connect.accepted, isDrivenByApp: connect.owner == .app
        )
    }

    func attach(state: SurfaceState<ID>, targeting: ConnectionTargeting<ID>, isPresent: @escaping (ID) -> Bool) {
        self.state = state
        self.targeting = targeting
        self.isPresent = isPresent
    }

    /// Begins a draft from `source` at `location`. False, changing nothing, while another
    /// interaction is active, when the source is not present, not connectable or being
    /// edited, or when the note is read-only.
    @discardableResult
    public func begin(from source: NoteEndpoint<ID>, at location: CGPoint) -> Bool {
        guard let state, let targeting, location.x.isFinite, location.y.isFinite, isPresent(source.content) else { return false }
        return state.beginConnection(source, at: location, isConnectable: targeting.isConnectable(source.content))
    }

    /// Moves the app's draft to `location` and finds its target. False when the app
    /// drives no draft.
    @discardableResult
    public func move(to location: CGPoint) -> Bool {
        guard let state, let targeting, location.x.isFinite, location.y.isFinite else { return false }
        let zoom = state.viewport.zoom
        return state.moveConnection(to: location) { source, point in
            targeting.target(from: source, at: point, zoom: zoom)
        }
    }

    /// Ends the app's draft: connects, reports a rejection, or does nothing, as a
    /// pointer release would (CN-4). False when the app drives no draft.
    @discardableResult
    public func end() -> Bool {
        guard let state else { return false }
        return state.endConnection(isPresent: isPresent)
    }

    /// Cancels the app's draft without an outcome. False when the app drives no draft.
    @discardableResult
    public func cancel() -> Bool {
        state?.cancelConnection() ?? false
    }
}
