import CoreGraphics

/// The connection being drafted, by the pointer or by the app (Stage 3e CN-3).
public struct NoteConnectionDraft<ID: Hashable & Sendable>: Sendable, Hashable {
    public let source: NoteEndpoint<ID>
    /// The draft's free end in world coordinates: the pointer, or the app's last `move`.
    public let location: CGPoint
    /// What releasing here connects to, if anything (CN-2).
    public let target: NoteEndpoint<ID>?
    /// Whether the note's connection rule accepts the connection to `target`.
    public let isAccepted: Bool
    /// Whether the app drives the draft through `NoteConnectionController`.
    public let isDrivenByApp: Bool
}
