import CoreGraphics

/// The hierarchy rules of Stage 3b over the index: what a drag moves (G-2), what a drop
/// lands in (G-3, RT-8), and what an app change during a drag must be checked against.
@MainActor
enum NoteHierarchy {

    /// G-2: the selected contents that are not pinned, and all their descendants, with
    /// their frames, in data order.
    static func moveSet<ID>(_ selection: Set<ID>, index: ContentIndex<ID>) -> [(id: ID, frame: CGRect)] {
        var moving = Set<Int>()
        for position in selection.compactMap({ index.positionByID[$0] }) where !index.isPinned(position) {
            moving.insert(position)
            moving.formUnion(index.descendants(of: position))
        }
        return moving.sorted().map { (index.ids[$0], index.frames[$0]) }
    }

    /// What the interaction layer draws during a resize: the resized content at its
    /// resized frame, then its descendants at their frames, in data order, so a resized
    /// container stays behind its members (Z-order).
    static func resizeSet<ID>(_ id: ID, frame: CGRect, index: ContentIndex<ID>) -> [(id: ID, frame: CGRect)] {
        guard let position = index.positionByID[id] else { return [(id, frame)] }
        return [(id, frame)] + index.descendants(of: position).map { (index.ids[$0], index.frames[$0]) }
    }

    /// The roots (moved contents whose parent is not moved) and parents at the press.
    static func hierarchy<ID>(_ start: [(id: ID, frame: CGRect)], index: ContentIndex<ID>) -> InteractionMachine<ID>.Hierarchy {
        let moving = Set(start.map(\.id))
        var result = InteractionMachine<ID>.Hierarchy()
        for entry in start {
            guard let position = index.positionByID[entry.id] else { continue }
            if let up = index.parent(position) {
                result.parents[entry.id] = index.ids[up]
                if !moving.contains(index.ids[up]) { result.roots.append(entry.id) }
            } else {
                result.roots.append(entry.id)
            }
        }
        return result
    }

    /// G-3: the front-most container that is not moving, not pinned and not a descendant
    /// of `root`, whose rotated frame contains the root's center at `frame`.
    static func dropTarget<ID>(_ root: ID, frame: CGRect, moving: Set<ID>, index: ContentIndex<ID>) -> ID? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let probe = CGRect(x: center.x - 0.5, y: center.y - 0.5, width: 1, height: 1)
        let candidates = index.positions(intersecting: probe).filter { position in
            index.isContainer(position) && !index.isPinned(position) && !moving.contains(index.ids[position])
                && index.placement(position).contains(center)
        }
        guard let rootPosition = index.positionByID[root] else { return index.drawingOrder(candidates).last.map { index.ids[$0] } }
        let descendants = Set(index.descendants(of: rootPosition))
        let allowed = candidates.filter { !descendants.contains($0) }
        // The innermost container wins: one that is no ancestor of another candidate.
        let ancestorsOfAllowed = Set(allowed.flatMap(index.ancestors(of:)))
        return index.drawingOrder(allowed).last { !ancestorsOfAllowed.contains($0) }.map { index.ids[$0] }
    }

    /// What an app change during a drag is checked against (G-2).
    static func probe<ID>(_ index: ContentIndex<ID>) -> InteractionMachine<ID>.HierarchyProbe {
        InteractionMachine<ID>.HierarchyProbe(
            parent: { id in index.positionByID[id].flatMap { index.parent($0) }.map { index.ids[$0] } },
            isPinned: { id in index.positionByID[id].map { index.isPinned($0) } ?? false },
            moveSet: { roots in Set(moveSet(Set(roots), index: index).map(\.id)) }
        )
    }
}
