import Foundation

/// An external drag over the note, by phase (Stage 3d T-2). Locations are in world space.
public enum NoteDrop<ID: Hashable & Sendable> {
    /// The drag entered the note.
    case entered(NoteTarget<ID>, CGPoint, [NSItemProvider])
    /// The drag moved over the note.
    case updated(NoteTarget<ID>, CGPoint, [NSItemProvider])
    /// The drag left the note without dropping.
    case exited
    /// The items were dropped.
    case performed(NoteTarget<ID>, CGPoint, [NSItemProvider])
}
