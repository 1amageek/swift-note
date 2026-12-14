import SwiftUI

/// Reads the system's click or tap count of the latest press on the note (Stage 3o TT-2), from
/// inside the edited content's view.
///
/// Two actions are equal when they read the same note: the count is read when the action is
/// called, so rebuilding the content's view with a new action does not invalidate views that
/// read it.
struct NotePressCountAction: Sendable, Equatable {

    private let owner: ObjectIdentifier
    private let action: @MainActor @Sendable () -> Int

    init(owner: ObjectIdentifier, _ action: @escaping @MainActor @Sendable () -> Int) {
        self.owner = owner
        self.action = action
    }

    static func == (lhs: NotePressCountAction, rhs: NotePressCountAction) -> Bool {
        lhs.owner == rhs.owner
    }

    @MainActor
    func callAsFunction() -> Int {
        action()
    }
}
