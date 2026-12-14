import SwiftUI

/// Gives the keys back to the note while the content stays edited, when its text input went
/// away (Stage 3o TT-6).
///
/// Two actions are equal when they return the keys to the same note, so rebuilding the
/// content's view with a new action does not invalidate views that read it.
struct NoteReturnKeysAction: Sendable, Equatable {

    private let owner: ObjectIdentifier
    private let action: @MainActor @Sendable () -> Void

    init(owner: ObjectIdentifier, _ action: @escaping @MainActor @Sendable () -> Void) {
        self.owner = owner
        self.action = action
    }

    static func == (lhs: NoteReturnKeysAction, rhs: NoteReturnKeysAction) -> Bool {
        lhs.owner == rhs.owner
    }

    @MainActor
    func callAsFunction() {
        action()
    }
}
