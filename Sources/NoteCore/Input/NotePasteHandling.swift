/// The app's handling of the paste action on the surface (SPEC, Paste): whether it has
/// something to paste now, and pasting it.
struct NotePasteHandling {
    let canPaste: @MainActor () -> Bool
    let perform: @MainActor () -> Void
}
