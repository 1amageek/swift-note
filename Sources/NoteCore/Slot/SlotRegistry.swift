import CoreGraphics

/// Slots declared by content views, kept per content after its view leaves residency
/// (Stage 3k S-1).
@MainActor
final class SlotRegistry<ID: Hashable & Sendable> {

    private struct Declaration: Equatable {
        let slots: [NoteSlot]
        let size: CGSize
    }

    private var declarations: [ID: Declaration] = [:]

    var isEmpty: Bool { declarations.isEmpty }

    /// Returns whether the declaration changed.
    func declare(_ id: ID, slots: [NoteSlot], size: CGSize) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        var names = Set<String>()
        let unique = slots.filter { names.insert($0.name).inserted }
        let declaration = unique.isEmpty ? nil : Declaration(slots: unique, size: size)
        guard declarations[id] != declaration else { return false }
        declarations[id] = declaration
        return true
    }

    func prune(keeping isPresent: (ID) -> Bool) {
        for id in declarations.keys where !isPresent(id) {
            declarations[id] = nil
        }
    }

    /// Whether a content's declared slots are those of its frame: they were declared at that
    /// size. After the app changed the size, until the view declares again, they are not.
    func isCurrent(_ id: ID, frame: CGRect, tolerance: CGFloat) -> Bool {
        guard let declaration = declarations[id] else { return false }
        return abs(declaration.size.width - frame.width) < tolerance && abs(declaration.size.height - frame.height) < tolerance
    }

    /// A content's slots in world space when it is at `frame`.
    func slots(of id: ID, frame: CGRect) -> [NoteSlot] {
        guard let declaration = declarations[id] else { return [] }
        let sx = frame.width / declaration.size.width, sy = frame.height / declaration.size.height
        return declaration.slots.map { slot in
            NoteSlot(
                name: slot.name,
                frame: CGRect(
                    x: frame.minX + slot.frame.minX * sx, y: frame.minY + slot.frame.minY * sy,
                    width: slot.frame.width * sx, height: slot.frame.height * sy
                ),
                holds: slot.holds, accepts: slot.accepts
            )
        }
    }
}
