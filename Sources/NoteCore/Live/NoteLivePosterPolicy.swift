/// When a poster is captured.
public enum NoteLivePosterTiming: Sendable, Hashable {
    /// NoteCore captures at the lifecycle point.
    case automatic
    /// The live view writes or requests posters itself through `NoteLivePosterContext`.
    case manual
}

/// When `LiveNode` updates its poster (L-4, L-5).
public struct NoteLivePosterPolicy: Sendable, Hashable {
    /// The first poster, while the content warms up without one.
    public var initialCapture: NoteLivePosterTiming
    /// The poster taken when an interaction ends, before the Canvas draws again.
    public var interactionEndCapture: NoteLivePosterTiming

    public init(initialCapture: NoteLivePosterTiming = .automatic, interactionEndCapture: NoteLivePosterTiming = .automatic) {
        self.initialCapture = initialCapture
        self.interactionEndCapture = interactionEndCapture
    }

    public static let automatic = NoteLivePosterPolicy()
    public static let manual = NoteLivePosterPolicy(initialCapture: .manual, interactionEndCapture: .manual)
}
