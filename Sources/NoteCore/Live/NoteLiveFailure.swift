/// A poster that could not be produced (L-4). The content keeps what it had: its live
/// view during warmup or a pending handoff, or its previous poster.
public struct NoteLiveFailure: Error, Sendable, CustomStringConvertible {

    public enum Stage: String, Sendable, Hashable {
        /// Capturing the window region of the mounted view (macOS).
        case mountedWindowCapture
        /// Rendering the mounted view hierarchy (iOS).
        case mountedViewCapture
        /// Validating and normalizing a poster to the content's size and scale.
        case normalization
        /// No provider could capture: no native provider, and no mounted view that is
        /// visible (the row is not mounted, or hidden).
        case noProvider
        /// The native provider returned no snapshot.
        case nativeCapture
    }

    public let stage: Stage
    public let reason: String

    public var description: String { "stage=\(stage.rawValue) \(reason)" }
}
