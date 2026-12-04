import CoreGraphics

/// Where moved contents are dropped: into a slot or the container under them (G-3, Stage 3k
/// S-4), for the pointer's and the app's moves.
@MainActor
struct DropTargeting<ID: Hashable & Sendable> {
    let index: ContentIndex<ID>
    let sources: [ContentSource<ID>]
    let slots: SlotRegistry<ID>

    /// The target of each moved root, asked in order; nil when nothing can hold anything.
    func target(moving: Set<ID>) -> ((ID, CGRect) -> InteractionMachine<ID>.DropTarget)? {
        guard index.hasHierarchy || index.hasContainers || !slots.isEmpty else { return nil }
        var taken = Set<SlotPlacement.Landing<ID>>()
        return { root, frame in
            if SlotPlacement.staysInSlot(root, frame: frame, index: index, slots: slots) {
                let parent = index.positionByID[root].flatMap { index.parent($0) }.map { index.ids[$0] }
                return .init(parent: parent)
            }
            if fillsSlots(root),
               let landing = SlotPlacement.landing(root, frame: frame, moving: moving, taken: taken, index: index, slots: slots) {
                taken.insert(landing)
                return .init(parent: landing.content, slot: landing.slot)
            }
            return .init(parent: NoteHierarchy.dropTarget(root, frame: frame, moving: moving, index: index))
        }
    }

    /// Whether the app lets a content be dropped into a slot (Stage 3k S-4).
    func fillsSlots(_ id: ID) -> Bool {
        guard let position = index.positionByID[id] else { return false }
        return sources[index.sourceIndices[position]].fillsSlots(at: index.dataOffsets[position])
    }
}
