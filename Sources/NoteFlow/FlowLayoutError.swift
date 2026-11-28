/// Why a layout produced no arrangement (F2-2).
public enum FlowLayoutError: Error {
    /// The layout threw.
    case layoutFailed(any Error)
    /// The layout returned an origin that is not finite.
    case nonFiniteOrigin
}
