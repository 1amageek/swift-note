import CoreGraphics

/// A hold on the note's empty space (SPEC, Holding Empty Space), reported to the app as it
/// goes: a finger's long press on iOS; on macOS a secondary click or a left click held still.
public struct NoteHold: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The hold began at `location` (H-1: once).
        case began
        /// The finger or the pointer moved while held.
        case moved
        /// It was released.
        case ended
        /// The platform cancelled it.
        case cancelled
    }

    public let phase: Phase
    /// The point in the note's own space: points from its top left.
    public let location: CGPoint
    /// The same point in the world.
    public let worldLocation: CGPoint

    public init(phase: Phase, location: CGPoint, worldLocation: CGPoint) {
        self.phase = phase
        self.location = location
        self.worldLocation = worldLocation
    }
}

/// The hold handling the platform host calls (SPEC, Holding Empty Space), built by `Note` from
/// its surface state.
struct NoteHostHolds {
    /// Whether the app takes holds at all.
    var isOffered: @MainActor () -> Bool = { false }
    /// Begins a hold at a point in the surface's space: on a held press (`fromPress`, the press's
    /// rectangle is cancelled) or a secondary press on empty space; true when one began.
    var begin: @MainActor (CGPoint, _ fromPress: Bool) -> Bool = { _, _ in false }
    /// Reports a later phase of the hold under way.
    var update: @MainActor (NoteHold.Phase, CGPoint) -> Void = { _, _ in }
}
