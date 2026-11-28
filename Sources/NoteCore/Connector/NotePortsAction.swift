import CoreGraphics
import SwiftUI

/// Declares a content's ports from inside its view, in the view's coordinates at the
/// size it was laid out at. Declarations replace the previous ones and are kept while
/// the view is not resident; the note scales them with the frame until the view
/// declares again.
///
/// Two actions are equal when they declare for the same content of the same note.
public struct NotePortsAction: Sendable, Equatable {

    private let owner: ObjectIdentifier
    private let id: any Hashable & Sendable
    private let action: @MainActor @Sendable ([NotePort], CGSize) -> Void

    init(owner: ObjectIdentifier, id: any Hashable & Sendable, _ action: @escaping @MainActor @Sendable ([NotePort], CGSize) -> Void) {
        self.owner = owner
        self.id = id
        self.action = action
    }

    public static func == (lhs: NotePortsAction, rhs: NotePortsAction) -> Bool {
        lhs.owner == rhs.owner && AnyHashable(lhs.id) == AnyHashable(rhs.id)
    }

    /// - Parameter size: the size the positions refer to (the view's size).
    @MainActor
    public func callAsFunction(_ ports: [NotePort], size: CGSize) {
        action(ports, size)
    }
}

extension EnvironmentValues {
    /// The port declaration of the content being built; nil outside a note.
    @Entry public var noteContentPorts: NotePortsAction? = nil
}
