import CoreGraphics

/// The app's handling of the paste action on the surface (SPEC, Paste): whether it has
/// something to paste now, and pasting it.
struct NotePasteHandling {
    let canPaste: @MainActor () -> Bool
    /// Pastes; given the world point the paste was asked at, nil when it has no place (P-3).
    let perform: @MainActor (CGPoint?) -> Void
}
