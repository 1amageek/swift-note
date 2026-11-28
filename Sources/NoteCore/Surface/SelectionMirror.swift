import Observation
import SwiftUI

/// The app's selection as observable state for content views.
///
/// Chunk symbols compare equal regardless of selection, so a selection change does not
/// rebuild every content of a chunk. Each content is wrapped in a `SelectionScope` that
/// reads this mirror; only the scopes re-evaluate, and only content views that read
/// `isNoteSelected` (and whose value changed) update.
@MainActor
@Observable
final class SelectionMirror<ID: Hashable & Sendable> {
    private(set) var ids: Set<ID> = []
    /// The content under the pointer (T-4).
    private(set) var hovered: ID?
    /// The content an external drag is over (T-4).
    private(set) var dropTarget: ID?

    func update(_ ids: Set<ID>) {
        if self.ids != ids { self.ids = ids }
    }

    func hover(_ id: ID?) {
        if hovered != id { hovered = id }
    }

    func drop(over id: ID?) {
        if dropTarget != id { dropTarget = id }
    }
}

/// Supplies `isNoteSelected` to one content from the selection mirror.
struct SelectionScope<ID: Hashable & Sendable, Content: View>: View {
    let id: ID
    let mirror: SelectionMirror<ID>
    let content: Content

    var body: some View {
        content
            .environment(\.isNoteSelected, mirror.ids.contains(id))
            .environment(\.isNoteHovered, mirror.hovered == id)
            .environment(\.isNoteDropTarget, mirror.dropTarget == id)
    }
}
