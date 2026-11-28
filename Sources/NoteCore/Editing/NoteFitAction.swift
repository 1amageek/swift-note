import CoreGraphics
import SwiftUI

/// Requests that the content's frame take a size, from inside the content's view.
///
/// Read it with `@Environment(\.noteFitContent)` and call it with the size the content
/// needs; `NoteTextBox` does this for its fitting modes. The note does not change the
/// frame itself: it reports a `NoteEdit.autoResize` to the app.
///
/// Two actions are equal when they report for the same content of the same note, so
/// rebuilding a content's view with a new action does not invalidate views that read it.
public struct NoteFitAction: Sendable, Equatable {

    private let owner: ObjectIdentifier
    private let id: any Hashable & Sendable
    private let action: @MainActor @Sendable (CGSize) -> Void

    init(owner: ObjectIdentifier, id: any Hashable & Sendable, _ action: @escaping @MainActor @Sendable (CGSize) -> Void) {
        self.owner = owner
        self.id = id
        self.action = action
    }

    public static func == (lhs: NoteFitAction, rhs: NoteFitAction) -> Bool {
        lhs.owner == rhs.owner && AnyHashable(lhs.id) == AnyHashable(rhs.id)
    }

    @MainActor
    public func callAsFunction(_ size: CGSize) {
        action(size)
    }
}

extension EnvironmentValues {
    /// The fit action of the content being built; nil outside a note.
    @Entry public var noteFitContent: NoteFitAction? = nil
}
