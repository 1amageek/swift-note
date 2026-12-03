import SwiftUI

/// Plain-value index of the contents a note shows, built from the app's data.
///
/// The index reads only each element's ID and frame. It is rebuilt when the app
/// hands the note new data and is never touched by viewport changes, so viewport
/// work does not depend on the app's data representation.
@MainActor
final class ContentIndex<ID: Hashable & Sendable> {

    /// IDs of valid contents, in data order. Position `i` refers to the same content
    /// in `ids`, `frames`, `sourceIndices` and `dataOffsets`.
    private(set) var ids: [ID] = []
    /// World-space frames of valid contents.
    private(set) var frames: [CGRect] = []
    /// Index of each valid content's declared collection (Stage 3a).
    private(set) var sourceIndices: [Int] = []
    /// Offset of each valid content's element from the start of its collection.
    private(set) var dataOffsets: [Int] = []
    private(set) var positionByID: [ID: Int] = [:]
    /// Rotation of each content in radians (Stage 3b RT-1); empty when no collection
    /// declares rotation. Read through `rotation(_:)` or after checking `hasRotation`.
    private(set) var rotations: [CGFloat] = []
    /// Bounding box of each rotated frame; the frame itself when not rotated.
    private(set) var bounds: [CGRect] = []
    // The arrays below are empty when no collection declares the property (their reads go
    // through the accessors), so a note without groups, locks or rotation pays nothing
    // per element when its data changes (P4).
    /// Parent position of each content after G-1 (missing and cyclic links removed).
    private var parents: [Int?] = []
    /// Child positions of each content, ascending.
    private var children: [[Int]] = []
    /// L-1: locked or inside a locked container.
    private var effectivelyLocked: [Bool] = []
    /// L-2: effectively locked, or holding an effectively locked descendant.
    private var pinned: [Bool] = []
    /// Contents that accept drops (G-3).
    private var containers: [Bool] = []
    /// Contents drawn behind the connectors (Stage 2b Z-1).
    private var behindConnectors: [Bool] = []

    /// The names contents are held under, by position (Stage 3k S-2).
    private(set) var heldNames: [Int: String] = [:]
    var hasHeldContents: Bool { !heldNames.isEmpty }
    /// Whether a child of the content at `position` is held under `name`.
    func holds(_ position: Int, name: String) -> Bool {
        !children.isEmpty && children[position].contains { heldNames[$0] == name }
    }

    func rotation(_ position: Int) -> CGFloat { rotations.isEmpty ? 0 : rotations[position] }
    func parent(_ position: Int) -> Int? { parents.isEmpty ? nil : parents[position] }
    func isEffectivelyLocked(_ position: Int) -> Bool { effectivelyLocked.isEmpty ? false : effectivelyLocked[position] }
    func isPinned(_ position: Int) -> Bool { pinned.isEmpty ? false : pinned[position] }
    func isContainer(_ position: Int) -> Bool { containers.isEmpty ? false : containers[position] }
    func isBehindConnectors(_ position: Int) -> Bool { behindConnectors.isEmpty ? false : behindConnectors[position] }
    /// Whether any content accepts drops.
    var hasContainers: Bool { containers.contains(true) }
    /// Whether any content has a parent or children (most notes have none).
    private(set) var hasHierarchy = false
    /// Whether any content is rotated.
    private(set) var hasRotation = false
    /// Issues found by the most recent sync.
    private(set) var issues: [NoteIssue<ID>] = []
    /// Increments on every sync; lets dependent views notice new data.
    private(set) var revision = 0
    /// Increments on every sync that found issues, so each set is reported once.
    private(set) var issueRevision = 0

    private var grid: SpatialGrid

    init(cellSize: CGFloat) {
        grid = SpatialGrid(cellSize: cellSize)
    }

    var count: Int { ids.count }

    /// Rebuilds the index from one collection (tests and single-collection callers).
    func sync<Data: RandomAccessCollection>(
        _ data: Data,
        frame: KeyPath<Data.Element, CGRect>,
        cellSize: CGFloat
    ) where Data.Element: Identifiable, Data.Element.ID == ID {
        sync([CollectionSource(NoteContents(data, frame: frame) { _ in EmptyView() })], cellSize: cellSize)
    }

    /// Rebuilds the index from the declared collections, in declaration order (A-3).
    /// Elements with a duplicate ID (also across collections) or an invalid frame are
    /// excluded and reported in `issues`.
    func sync(_ sources: [ContentSource<ID>], cellSize: CGFloat) {
        var builder = ContentIndexBuilder<ID>()
        for (sourceIndex, source) in sources.enumerated() {
            source.append(into: &builder, source: sourceIndex)
            // A later collection without a property gets defaults after an earlier one's.
            builder.finish()
        }
        let nextIDs = builder.ids, nextFrames = builder.frames, nextSources = builder.sources
        let nextOffsets = builder.offsets, nextPositions = builder.positions
        var nextIssues = builder.issues
        let count = nextIDs.count

        // RT-1: rotated bounds.
        rotations = builder.rotations ?? []
        hasRotation = rotations.contains { RotatedFrame(.zero, angle: $0).isRotated }
        bounds = hasRotation ? (0..<count).map { RotatedFrame(nextFrames[$0], angle: rotations[$0]).bounds } : nextFrames

        // G-1: parents of present contents, without cycles.
        var nextParents: [Int?] = []
        var nextChildren: [[Int]] = []
        if let parentIDs = builder.parentIDs {
            nextParents = [Int?](repeating: nil, count: count)
            for position in 0..<count {
                guard let parentID = parentIDs[position] else { continue }
                guard let parentPosition = nextPositions[parentID] else {
                    nextIssues.append(.missingParent(nextIDs[position]))
                    continue
                }
                nextParents[position] = parentPosition
            }
            // A content whose walk up returns to itself is on a cycle: its link is dropped.
            var onCycle = [Bool](repeating: false, count: count)
            for position in 0..<count where nextParents[position] != nil {
                var current = nextParents[position]
                var steps = 0
                while let up = current, steps <= count {
                    if up == position { onCycle[position] = true; break }
                    current = nextParents[up]
                    steps += 1
                }
            }
            for position in 0..<count where onCycle[position] {
                nextIssues.append(.parentCycle(nextIDs[position]))
                nextParents[position] = nil
            }
            nextChildren = [[Int]](repeating: [], count: count)
            for position in 0..<count {
                if let up = nextParents[position] { nextChildren[up].append(position) }
            }
        }
        hasHierarchy = nextParents.contains { $0 != nil }
        parents = hasHierarchy ? nextParents : []
        children = hasHierarchy ? nextChildren : []
        containers = builder.containers ?? []
        heldNames = builder.heldNames
        behindConnectors = builder.behindConnectors?.contains(true) == true ? builder.behindConnectors ?? [] : []

        // L-1, L-2.
        if builder.locked != nil || hasHierarchy {
            var locked = builder.locked ?? [Bool](repeating: false, count: count)
            if hasHierarchy {
                // Down from each root: inside a locked container is locked.
                func lockDown(_ position: Int, _ inherited: Bool) {
                    locked[position] = locked[position] || inherited
                    for child in nextChildren[position] { lockDown(child, locked[position]) }
                }
                for position in 0..<count where nextParents[position] == nil { lockDown(position, false) }
            }
            var pins = locked
            if hasHierarchy {
                func pinUp(_ position: Int) -> Bool {
                    var any = locked[position]
                    for child in nextChildren[position] where pinUp(child) { any = true }
                    pins[position] = any
                    return any
                }
                for position in 0..<count where nextParents[position] == nil { _ = pinUp(position) }
            }
            effectivelyLocked = locked
            pinned = pins
        } else {
            effectivelyLocked = []
            pinned = []
        }

        ids = nextIDs
        frames = nextFrames
        sourceIndices = nextSources
        dataOffsets = nextOffsets
        positionByID = nextPositions
        issues = nextIssues
        if grid.cellSize != cellSize {
            grid = SpatialGrid(cellSize: cellSize)
        }
        grid.rebuild(frames: bounds)
        revision &+= 1
        if !nextIssues.isEmpty {
            issueRevision &+= 1
        }
    }

    /// Positions of contents whose (rotated) bounds intersect `rect`, in data order.
    func positions(intersecting rect: CGRect) -> [Int] {
        grid.query(rect, frames: bounds)
    }

    /// Positions of contents whose rotated frames meet `rect` (RT-4), in data order.
    func positions(meeting rect: CGRect) -> [Int] {
        let candidates = grid.query(rect, frames: bounds)
        guard hasRotation else { return candidates }
        return candidates.filter { placement($0).intersects(rect) }
    }

    /// Ascending positions in drawing order, back to front (Stage 2b Z-1): those behind the
    /// connectors, then the others.
    func drawingOrder(_ positions: [Int]) -> [Int] {
        guard !behindConnectors.isEmpty else { return positions }
        return positions.filter { behindConnectors[$0] } + positions.filter { !behindConnectors[$0] }
    }

    /// The content hit at `point` (G-5, RT-3, Stage 2b Z-2): among the contents whose rotated
    /// frame contains it (those not behind the connectors, when there are any), one that is
    /// no ancestor of another, front-most.
    func topmostPosition(at point: CGPoint) -> Int? {
        let probe = CGRect(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1)
        let hits = grid.query(probe, frames: bounds).filter { hasRotation ? placement($0).contains(point) : frames[$0].contains(point) }
        let inFront = behindConnectors.isEmpty ? hits : hits.filter { !behindConnectors[$0] }
        let candidates = inFront.isEmpty ? hits : inFront
        guard hasHierarchy, candidates.count > 1 else { return candidates.last }
        let ancestorsOfCandidates = Set(candidates.flatMap(ancestors(of:)))
        return candidates.last { !ancestorsOfCandidates.contains($0) }
    }

    /// A content's frame with its rotation.
    func placement(_ position: Int) -> RotatedFrame {
        RotatedFrame(frames[position], angle: rotation(position))
    }

    /// Ancestor positions, nearest first.
    func ancestors(of position: Int) -> [Int] {
        var result: [Int] = []
        var current = parent(position)
        while let up = current, result.count <= count {
            result.append(up)
            current = parents[up]
        }
        return result
    }

    /// Descendant positions, ascending.
    func descendants(of position: Int) -> [Int] {
        guard hasHierarchy else { return [] }
        var result: [Int] = []
        var stack = children[position]
        while let next = stack.popLast() {
            result.append(next)
            stack.append(contentsOf: children[next])
        }
        return result.sorted()
    }

    /// A frame is valid when its origin and size are finite and its size is positive.
    /// Reads `size` directly: `CGRect.width` and `height` return the standardized
    /// (absolute) size and would accept a negative size.
    nonisolated static func isValid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0
    }
}

/// The index's arrays while a sync reads the collections; each collection appends its
/// elements directly, through code specialized for its type.
struct ContentIndexBuilder<ID: Hashable & Sendable> {
    var ids: [ID] = []
    var frames: [CGRect] = []
    var sources: [Int] = []
    var offsets: [Int] = []
    var positions: [ID: Int] = [:]
    var issues: [NoteIssue<ID>] = []
    // Per-element properties, created when a collection first declares one and padded
    // with defaults for the elements before it (and after it, at the end).
    var rotations: [CGFloat]?
    var parentIDs: [ID?]?
    var locked: [Bool]?
    var containers: [Bool]?
    var behindConnectors: [Bool]?
    /// The names contents are held under, by position (Stage 3k); few contents have one.
    var heldNames: [Int: String] = [:]

    /// Adds one element, or reports it (I-6). Returns whether it was added.
    @discardableResult
    mutating func append(_ id: ID, frame: CGRect, source: Int, offset: Int) -> Bool {
        guard ContentIndex<ID>.isValid(frame) else {
            issues.append(.invalidFrame(id))
            return false
        }
        guard positions[id] == nil else {
            issues.append(.duplicateID(id))
            return false
        }
        positions[id] = ids.count
        ids.append(id)
        frames.append(frame)
        sources.append(source)
        offsets.append(offset)
        return true
    }

    /// The declared properties of the element just added (Stage 3b), when its collection
    /// declares any.
    mutating func appendProperties(rotation: CGFloat?, parent: ID??, isLocked: Bool?, isContainer: Bool?, isBehindConnectors: Bool?) {
        let before = ids.count - 1
        if let rotation {
            if rotations == nil { rotations = [CGFloat](repeating: 0, count: before) }
            rotations?.append(rotation.isFinite ? rotation : 0)
        }
        if let parent {
            if parentIDs == nil { parentIDs = [ID?](repeating: nil, count: before) }
            parentIDs?.append(parent)
        }
        if let isLocked {
            if locked == nil { locked = [Bool](repeating: false, count: before) }
            locked?.append(isLocked)
        }
        if let isContainer {
            if containers == nil { containers = [Bool](repeating: false, count: before) }
            containers?.append(isContainer)
        }
        if let isBehindConnectors {
            if behindConnectors == nil { behindConnectors = [Bool](repeating: false, count: before) }
            behindConnectors?.append(isBehindConnectors)
        }
    }

    /// Pads the properties some collections declared to one value per element.
    mutating func finish() {
        let count = ids.count
        if let current = rotations?.count, current < count { rotations?.append(contentsOf: repeatElement(0, count: count - current)) }
        if let current = parentIDs?.count, current < count { parentIDs?.append(contentsOf: repeatElement(nil, count: count - current)) }
        if let current = locked?.count, current < count { locked?.append(contentsOf: repeatElement(false, count: count - current)) }
        if let current = containers?.count, current < count { containers?.append(contentsOf: repeatElement(false, count: count - current)) }
        if let current = behindConnectors?.count, current < count { behindConnectors?.append(contentsOf: repeatElement(false, count: count - current)) }
    }
}
