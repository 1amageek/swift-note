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

    /// The same declaration with the app's own ports added to every declaration, for a
    /// content made of a view that declares ports itself (a `NoteTable`'s rows) and the
    /// app's handles: `.environment(\.noteContentPorts, declarePorts?.appending { size in
    /// handles(in: size) })` around that view. `ports` gets the size of each declaration
    /// and returns positions at that size. Equal to `self`: it declares for the same
    /// content, so replacing `ports` does not make the view declare again. The view
    /// declares when its own geometry changes, so `ports` must depend only on the size.
    public func appending(_ ports: @escaping @MainActor @Sendable (CGSize) -> [NotePort]) -> NotePortsAction {
        let action = self.action
        return NotePortsAction(owner: owner, id: id) { list, size in
            action(list + ports(size), size)
        }
    }
}

extension EnvironmentValues {
    /// The port declaration of the content being built; nil outside a note.
    @Entry public var noteContentPorts: NotePortsAction? = nil
}
