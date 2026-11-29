import CoreGraphics

/// Plain-value index of the connectors a note draws, rebuilt when the app's data
/// changes (C-2): valid connectors in data order, the connectors attached to each
/// content, and a spatial grid over conservative bounds.
@MainActor
final class ConnectorIndex<ID: Hashable & Sendable> {

    private(set) var records: [ConnectorRecord<ID>] = []
    private(set) var positionByID: [ID: Int] = [:]
    /// Positions of the connectors attached to each content.
    private(set) var attached: [ID: [Int]] = [:]
    /// IDs of the connectors left out as dangling, per present content they attach to:
    /// deleting that content deletes them too.
    private(set) var danglingAttached: [ID: [ID]] = [:]
    private(set) var issues: [NoteIssue<ID>] = []
    private(set) var issueRevision = 0
    private var bounds: [CGRect] = []
    private var grid: SpatialGrid
    private var lastIssues: [NoteIssue<ID>] = []
    /// Inputs of the last full rebuild, for the fast path.
    private var lastInput: [ConnectorRecord<ID>] = []
    private var lastContentFrames: [ID: CGRect] = [:]

    init(cellSize: CGFloat) {
        grid = SpatialGrid(cellSize: cellSize)
    }

    var isEmpty: Bool { records.isEmpty }

    /// Rebuilds from the app's connectors. Connectors whose ends are not both present
    /// contents, or whose ID repeats a content's or an earlier connector's, are left out
    /// and reported (C-1).
    func sync(_ input: [ConnectorRecord<ID>], contents: ContentIndex<ID>, cellSize: CGFloat) {
        // The fast path runs only when the last rebuild kept every connector (no issues),
        // so `records` is the input itself.
        if grid.cellSize == cellSize, Self.sameLayout(input, lastInput), refreshBounds(input, contents: contents) {
            // Styles may differ in what does not affect bounds (color, dash, marks, label text).
            records = input
            lastInput = input
            return
        }
        var nextRecords: [ConnectorRecord<ID>] = []
        var nextPositions: [ID: Int] = [:]
        var nextAttached: [ID: [Int]] = [:]
        var nextBounds: [CGRect] = []
        var nextIssues: [NoteIssue<ID>] = []
        var nextDangling: [ID: [ID]] = [:]
        nextRecords.reserveCapacity(input.count)
        nextBounds.reserveCapacity(input.count)
        for record in input {
            guard contents.positionByID[record.id] == nil, nextPositions[record.id] == nil else {
                nextIssues.append(.duplicateID(record.id))
                continue
            }
            guard let source = contents.positionByID[record.connection.source.content],
                  let target = contents.positionByID[record.connection.target.content] else {
                nextIssues.append(.danglingConnector(record.id))
                for end in Set([record.connection.source.content, record.connection.target.content]) where contents.positionByID[end] != nil {
                    nextDangling[end, default: []].append(record.id)
                }
                continue
            }
            let position = nextRecords.count
            nextPositions[record.id] = position
            nextRecords.append(record)
            nextAttached[record.connection.source.content, default: []].append(position)
            if record.connection.target.content != record.connection.source.content {
                nextAttached[record.connection.target.content, default: []].append(position)
            }
            nextBounds.append(Self.bounds(contents.bounds[source], contents.bounds[target], joints: record.connection.joints, style: record.style))
        }
        lastInput = input
        lastContentFrames = Dictionary(uniqueKeysWithValues: nextAttached.keys.compactMap { id in
            contents.positionByID[id].map { (id, contents.bounds[$0]) }
        })
        records = nextRecords
        positionByID = nextPositions
        attached = nextAttached
        danglingAttached = nextDangling
        bounds = nextBounds
        if grid.cellSize != cellSize {
            grid = SpatialGrid(cellSize: cellSize)
        }
        grid.rebuild(frames: nextBounds)
        issues = nextIssues
        if nextIssues != lastIssues {
            lastIssues = nextIssues
            if !nextIssues.isEmpty { issueRevision &+= 1 }
        }
    }

    /// Fast path when the app's connectors are unchanged: if the last rebuild kept every
    /// connector, the same contents are present for every connector and no content took
    /// a connector's ID, recomputes only the bounds of connectors attached to contents
    /// whose frame changed. Returns false when a full rebuild is needed.
    private func refreshBounds(_ input: [ConnectorRecord<ID>], contents: ContentIndex<ID>) -> Bool {
        // A left-out connector (dangling, duplicate) may have become valid, and positions
        // would not match the input.
        guard issues.isEmpty else { return false }
        var moved: [(id: ID, frame: CGRect)] = []
        for (id, frame) in lastContentFrames {
            guard let position = contents.positionByID[id] else { return false }
            if contents.bounds[position] != frame { moved.append((id, contents.bounds[position])) }
        }
        for record in input where contents.positionByID[record.id] != nil {
            return false
        }
        guard !moved.isEmpty else { return true }
        var changed = Set<Int>()
        for (id, frame) in moved {
            lastContentFrames[id] = frame
            changed.formUnion(attached[id] ?? [])
        }
        for position in changed {
            let record = records[position]
            guard let source = contents.positionByID[record.connection.source.content],
                  let target = contents.positionByID[record.connection.target.content] else { return false }
            let next = Self.bounds(contents.bounds[source], contents.bounds[target], joints: record.connection.joints, style: record.style)
            grid.move(position, from: bounds[position], to: next)
            bounds[position] = next
        }
        return true
    }

    /// Whether two inputs name the same connectors with the same ends and the same style
    /// values that bounds depend on. Comparing whole styles (colors) costs several
    /// milliseconds for tens of thousands of connectors, and colors do not affect the index.
    private static func sameLayout(_ lhs: [ConnectorRecord<ID>], _ rhs: [ConnectorRecord<ID>]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (a, b) in zip(lhs, rhs) {
            // Everything the bounds depend on (`bounds(of:)`).
            guard a.id == b.id, a.connection == b.connection, a.style.lineWidth == b.style.lineWidth,
                  a.style.lineScalesWithZoom == b.style.lineScalesWithZoom, a.style.curvature == b.style.curvature,
                  a.style.labelScalesWithZoom == b.style.labelScalesWithZoom,
                  a.style.sourceMark == b.style.sourceMark, a.style.targetMark == b.style.targetMark,
                  (a.style.label == nil) == (b.style.label == nil) else { return false }
        }
        return true
    }

    /// Positions of connectors whose bounds intersect `rect`, in data order.
    func positions(intersecting rect: CGRect) -> [Int] {
        grid.query(rect, frames: bounds)
    }

    /// Connectors to draw in a pass (C-2): those whose bounds meet `rect`, plus those
    /// attached to contents drawn away from their indexed frames (dragged or resized),
    /// whose bounds may no longer cover where they are; in data order.
    func positions(intersecting rect: CGRect, attachedTo moved: some Collection<ID>) -> [Int] {
        var positions = positions(intersecting: rect)
        guard !moved.isEmpty else { return positions }
        var seen = Set(positions)
        for id in moved {
            for position in attached[id] ?? [] where seen.insert(position).inserted {
                positions.append(position)
            }
        }
        positions.sort()
        return positions
    }

    /// Connectors whose two ends are both among `ids`, with their joints (J-5).
    func routes(between ids: Set<ID>) -> [InteractionMachine<ID>.Route] {
        var positions = Set<Int>()
        for id in ids {
            for position in attached[id] ?? [] {
                let connection = records[position].connection
                if ids.contains(connection.source.content), ids.contains(connection.target.content) {
                    positions.insert(position)
                }
            }
        }
        return positions.sorted().map { position in
            let record = records[position]
            return .init(id: record.id, ends: [record.connection.source.content, record.connection.target.content], joints: record.connection.joints)
        }
    }

    /// A rectangle containing the connector's path, label and end marks for these
    /// content frames, wherever its ends attach.
    static func bounds(_ source: CGRect, _ target: CGRect, joints: [NoteJoint] = [], style: NoteConnectorStyle) -> CGRect {
        var union = source.union(target)
        for joint in joints {
            union = union.union(CGRect(origin: joint.point, size: .zero))
            for offset in [joint.incoming, joint.outgoing].compactMap({ $0 }) {
                union = union.union(CGRect(x: joint.point.x + offset.dx, y: joint.point.y + offset.dy, width: 0, height: 0))
            }
        }
        // A curve's controls reach `controlDistance` of a segment's length from its ends;
        // a segment touching a content starts on its border, at most half its diagonal
        // farther than its center.
        let points = [ConnectorGeometry.center(source)] + joints.map(\.point) + [ConnectorGeometry.center(target)]
        var longest: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            longest = max(longest, hypot(b.x - a.x, b.y - a.y))
        }
        if !joints.isEmpty {
            longest += max(hypot(source.width, source.height), hypot(target.width, target.height)) / 2
        }
        // A screen-sized line is wider in world units when zoomed out: counted at the same
        // lowest zoom as screen-sized labels.
        let lineWidth = style.lineScalesWithZoom ? style.lineWidth : style.lineWidth / RenderSnapshot.ConnectorLabel.lowestScreenSizedZoom
        let openArrow = style.sourceMark == .openArrow || style.targetMark == .openArrow
            ? NoteConnectorStyle.openArrowLength * (style.lineScalesWithZoom ? 1 : 1 / RenderSnapshot.ConnectorLabel.lowestScreenSizedZoom)
            : 0
        let margin = ConnectorGeometry.controlDistance(longest, style.curvature)
            + max(ConnectorGeometry.markSize(style.lineWidth), openArrow) + lineWidth
        // The label box is centered on the route. A label kept at its screen size is
        // larger in world units when zoomed out: its box is counted at the default lowest
        // zoom (a lower zoom limit can cull a label reaching farther).
        let labelScale = style.labelScalesWithZoom ? 1 : 1 / RenderSnapshot.ConnectorLabel.lowestScreenSizedZoom
        let label = style.label == nil ? CGSize.zero : CGSize(
            width: (RenderSnapshot.ConnectorLabel.maximumSize.width / 2 + 5) * labelScale,
            height: (RenderSnapshot.ConnectorLabel.maximumSize.height / 2 + 2) * labelScale
        )
        return union.insetBy(dx: -(margin + label.width), dy: -(margin + label.height))
    }
}
