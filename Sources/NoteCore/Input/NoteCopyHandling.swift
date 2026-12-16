import CoreGraphics

/// The app's handling of the copy, cut and duplicate actions on the surface (SPEC, Copy): what
/// is copied and how is the app's; the note decides when the actions are its own and removes
/// what a cut copied.
struct NoteCopyHandling<ID: Hashable & Sendable> {
    /// Whether these selected contents and connectors (C-2) can be copied.
    let canCopy: @MainActor ([ID]) -> Bool
    /// Copies them; true when it copied (a cut removes them only then, C-4).
    let copy: @MainActor ([ID]) -> Bool
    /// Duplicates them in place; nil when the app does not duplicate.
    let duplicate: (@MainActor ([ID]) -> Void)?
}

/// The edit actions the platform host answers for the note (SPEC, Copy), built by `Note` from
/// its surface state.
struct NoteHostCopyActions {
    var canCopy: @MainActor () -> Bool = { false }
    var canCut: @MainActor () -> Bool = { false }
    var canDuplicate: @MainActor () -> Bool = { false }
    var copy: @MainActor () -> Bool = { false }
    var cut: @MainActor () -> Bool = { false }
    var duplicate: @MainActor () -> Bool = { false }
}

/// What a held press opens (iOS; SPEC, Paste and Copy, the long-press menu).
enum NoteHeldMenu: Equatable {
    /// On empty space: the system's Paste.
    case paste
    /// On a content, which the press selected: Cut, Copy and Duplicate.
    case selection
    /// On empty space, taken by the app (SPEC, Holding Empty Space): no menu; the press's
    /// moves and release are the hold's.
    case hold
}
