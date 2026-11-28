/// Whether a `LiveNode` keeps its live view mounted while the Canvas draws its poster.
///
/// This controls view identity, not visibility. SwiftUI-only live views rebuild
/// cheaply, so the default mounts them only while needed. Native views whose renderer,
/// scroll state or helper process depends on staying attached (`WKWebView`,
/// `MKMapView`) should use `.persistent`.
public enum NoteLiveMountPolicy: Sendable, Hashable {
    /// Mounted only while the content is live (warmup, interaction, handoff).
    case onInteraction
    /// Mounted while the content is resident; hidden while the Canvas draws it.
    case persistent
}
