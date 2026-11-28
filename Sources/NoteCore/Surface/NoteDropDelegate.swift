import SwiftUI
import UniformTypeIdentifiers

/// Reports an external drag over the note to the app by phase (Stage 3d T-2) and keeps
/// the drop target observable (T-4).
@MainActor
struct NoteDropDelegate<ID: Hashable & Sendable>: DropDelegate {
    let types: [UTType]
    let handler: (NoteDrop<ID>) -> Bool
    /// The target and world location of a point in the note's space.
    let locate: (CGPoint) -> (NoteTarget<ID>, CGPoint)
    let setTarget: (NoteTarget<ID>?) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: types)
    }

    func dropEntered(info: DropInfo) {
        enter(at: info.location, providers: info.itemProviders(for: types))
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: update(at: info.location, providers: info.itemProviders(for: types)) ? .copy : .forbidden)
    }

    func dropExited(info: DropInfo) {
        exit()
    }

    func performDrop(info: DropInfo) -> Bool {
        perform(at: info.location, providers: info.itemProviders(for: types))
    }

    // The phases on a location in the note's space (SwiftUI's `DropInfo` cannot be made
    // outside a drag session, so these carry the logic).

    func enter(at location: CGPoint, providers: [NSItemProvider]) {
        let (target, world) = locate(location)
        setTarget(target)
        _ = handler(.entered(target, world, providers))
    }

    func update(at location: CGPoint, providers: [NSItemProvider]) -> Bool {
        let (target, world) = locate(location)
        setTarget(target)
        return handler(.updated(target, world, providers))
    }

    func exit() {
        setTarget(nil)
        _ = handler(.exited)
    }

    func perform(at location: CGPoint, providers: [NSItemProvider]) -> Bool {
        let (target, world) = locate(location)
        setTarget(nil)
        return handler(.performed(target, world, providers))
    }
}

/// Installs the drop delegate only when the app takes drops.
struct DropModifier<ID: Hashable & Sendable>: ViewModifier {
    let drop: NoteSurface<ID>.DropHandling?
    let delegate: NoteDropDelegate<ID>?

    func body(content: Content) -> some View {
        if let drop, let delegate {
            content.onDrop(of: drop.types, delegate: delegate)
        } else {
            content
        }
    }
}
