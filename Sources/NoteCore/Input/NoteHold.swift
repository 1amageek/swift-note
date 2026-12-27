import CoreGraphics
import Foundation

/// A hold on the note's empty space (SPEC, Holding Empty Space), reported to the app as it
/// goes: a finger's long press on iOS; on either platform a secondary click or a left click held still.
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

    /// What began a hold.
    public enum Source: Equatable, Sendable {
        /// A press held still: a finger's long press, or a left click held.
        case press
        /// A secondary click: a right click, a two-finger click.
        case secondaryClick
    }

    public let phase: Phase
    /// What began this hold; the same for each of its phases.
    public let source: Source
    /// Whether this sequence began with a mouse or trackpad, including on iPad.
    public let isPointer: Bool
    /// The point in the note's own space: points from its top left.
    public let location: CGPoint
    /// The same point in the world.
    public let worldLocation: CGPoint

    /// How long a press is held still before it is a hold, on iOS and macOS (2026-12-16:
    /// shorter than UIKit's 0.5 s long press, which felt long for opening a menu).
    static let duration: TimeInterval = 0.35
    /// UIKit's long-press duration (`UILongPressGestureRecognizer.minimumPressDuration`'s
    /// default), kept by the paste and copy menus when the app takes no holds.
    static let systemPressDuration: TimeInterval = 0.5

    public init(phase: Phase, source: Source = .press, location: CGPoint, worldLocation: CGPoint, isPointer: Bool = false) {
        self.phase = phase
        self.source = source
        self.isPointer = isPointer || source == .secondaryClick
        self.location = location
        self.worldLocation = worldLocation
    }
}

/// The hold handling the platform host calls (SPEC, Holding Empty Space), built by `Note` from
/// its surface state.
struct NoteHostHolds {
    /// Whether the app takes holds at all.
    var isOffered: @MainActor () -> Bool = { false }
    /// Begins a pointer hold at a point in the surface's space: on a held press (`fromPress`, the press's
    /// rectangle is cancelled) or a secondary press on empty space; true when one began.
    var begin: @MainActor (CGPoint, _ fromPress: Bool) -> Bool = { _, _ in false }
    /// Reports a later phase of the hold under way.
    var update: @MainActor (NoteHold.Phase, CGPoint) -> Void = { _, _ in }
}
