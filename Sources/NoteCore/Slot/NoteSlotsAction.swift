import CoreGraphics
import SwiftUI

/// Declares a content's slots from inside its view, in the view's coordinates at the size
/// it was laid out at. A declaration replaces the previous one and is kept while the view
/// is not resident (Stage 3k S-1).
///
/// Two actions are equal when they declare for the same content of the same note.
public struct NoteSlotsAction: Sendable, Equatable {

    private let owner: ObjectIdentifier
    private let id: any Hashable & Sendable
    private let action: @MainActor @Sendable ([NoteSlot], CGSize) -> Void

    init(owner: ObjectIdentifier, id: any Hashable & Sendable, _ action: @escaping @MainActor @Sendable ([NoteSlot], CGSize) -> Void) {
        self.owner = owner
        self.id = id
        self.action = action
    }

    public static func == (lhs: NoteSlotsAction, rhs: NoteSlotsAction) -> Bool {
        lhs.owner == rhs.owner && AnyHashable(lhs.id) == AnyHashable(rhs.id)
    }

    /// - Parameter size: the size the frames refer to (the view's size).
    @MainActor
    public func callAsFunction(_ slots: [NoteSlot], size: CGSize) {
        action(slots, size)
    }
}

extension EnvironmentValues {
    /// The slot declaration of the content being built; nil outside a note.
    @Entry public var noteContentSlots: NoteSlotsAction? = nil
}
