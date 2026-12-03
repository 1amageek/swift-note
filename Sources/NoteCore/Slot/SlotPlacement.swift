import CoreGraphics

/// The slot rules over the index (Stage 3k): where held contents belong and which slot a
/// released content lands in.
@MainActor
enum SlotPlacement {

    /// S-2: the frame each held content needs, in data order, at the app's frames.
    static func frames<ID>(index: ContentIndex<ID>, slots: SlotRegistry<ID>, tolerance: CGFloat = 1) -> [(id: ID, parent: ID, frame: CGRect, needed: CGRect)] {
        guard !slots.isEmpty, index.hasHeldContents else { return [] }
        var byParent: [Int: [String: CGRect]] = [:]
        var result: [(id: ID, parent: ID, frame: CGRect, needed: CGRect)] = []
        for (position, name) in index.heldNames.sorted(by: { $0.key < $1.key }) {
            guard let parent = index.parent(position), !RotatedFrame(index.frames[parent], angle: index.rotation(parent)).isRotated,
                  slots.isCurrent(index.ids[parent], frame: index.frames[parent], tolerance: tolerance) else { continue }
            let held = byParent[parent] ?? Dictionary(
                slots.slots(of: index.ids[parent], frame: index.frames[parent]).compactMap { slot in slot.holds.map { ($0, slot.frame) } },
                uniquingKeysWith: { first, _ in first }
            )
            byParent[parent] = held
            guard let needed = held[name], needed.width > 0, needed.height > 0 else { continue }
            result.append((index.ids[position], index.ids[parent], index.frames[position], needed))
        }
        return result
    }

    struct Landing<ID: Hashable & Sendable>: Hashable {
        let content: ID
        let slot: String
        let frame: CGRect
    }

    /// Whether `root`'s center at `frame` is in the slot that already holds it (S-4).
    static func staysInSlot<ID>(_ root: ID, frame: CGRect, index: ContentIndex<ID>, slots: SlotRegistry<ID>) -> Bool {
        guard let position = index.positionByID[root], let name = index.heldNames[position], let parent = index.parent(position) else { return false }
        return slots.slots(of: index.ids[parent], frame: index.frames[parent])
            .contains { $0.holds == name && $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
    }

    /// S-4: the accepting slot under `root`'s center at `frame`.
    static func landing<ID>(
        _ root: ID, frame: CGRect, moving: Set<ID>, taken: Set<Landing<ID>> = [],
        index: ContentIndex<ID>, slots: SlotRegistry<ID>
    ) -> Landing<ID>? {
        guard !slots.isEmpty else { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let probe = CGRect(x: center.x - 0.5, y: center.y - 0.5, width: 1, height: 1)
        let descendants = index.positionByID[root].map { Set(index.descendants(of: $0)) } ?? []
        for position in index.drawingOrder(index.positions(intersecting: probe)).reversed() {
            let id = index.ids[position]
            guard !moving.contains(id), !index.isPinned(position), !descendants.contains(position),
                  !RotatedFrame(index.frames[position], angle: index.rotation(position)).isRotated else { continue }
            guard let slot = slots.slots(of: id, frame: index.frames[position]).first(where: { $0.accepts && $0.frame.contains(center) }) else { continue }
            if let holds = slot.holds, index.holds(position, name: holds) { continue }
            let landing = Landing(content: id, slot: slot.name, frame: slot.frame)
            if taken.contains(landing) { continue }
            return landing
        }
        return nil
    }
}
