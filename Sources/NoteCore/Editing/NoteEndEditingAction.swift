/// Ends the note's editing from inside the edited content's view (for example on
/// Escape). Read it with `@Environment(\.noteEndEditing)`.
public struct NoteEndEditingAction: Sendable {

    private let action: @MainActor @Sendable () -> Void

    init(_ action: @escaping @MainActor @Sendable () -> Void) {
        self.action = action
    }

    @MainActor
    public func callAsFunction() {
        action()
    }
}
