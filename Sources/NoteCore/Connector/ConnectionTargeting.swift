import CoreGraphics

/// Where connection drafts start and end (Stage 3e CN-2), for the pointer and for the
/// app's drafts alike (CN-3): one value built from the note's current index, sources,
/// ports and rule.
@MainActor
struct ConnectionTargeting<ID: Hashable & Sendable> {
    let index: ContentIndex<ID>
    let sources: [ContentSource<ID>]
    let ports: PortRegistry<ID>
    let rule: (NoteConnection<ID>) -> Bool
    /// Screen distance of the handle size: the reach of ports and the border band.
    let handleSize: CGFloat

    private func source(_ position: Int) -> (ContentSource<ID>, Int) {
        (sources[index.sourceIndices[position]], index.dataOffsets[position])
    }

    private func angle(_ position: Int) -> CGFloat {
        index.hasRotation ? index.rotation(position) : 0
    }

    func isConnectable(_ id: ID) -> Bool {
        guard let position = index.positionByID[id] else { return false }
        let (contentSource, offset) = source(position)
        return contentSource.isConnectable(at: offset)
    }

    /// The distance from `point` to the border of a rotated frame, inside or outside.
    static func borderDistance(_ point: CGPoint, of placement: RotatedFrame) -> CGFloat {
        let local = placement.toLocal(point)
        let frame = placement.frame
        let dx = max(frame.minX - local.x, 0, local.x - frame.maxX)
        let dy = max(frame.minY - local.y, 0, local.y - frame.maxY)
        if dx > 0 || dy > 0 { return hypot(dx, dy) }
        return min(local.x - frame.minX, frame.maxX - local.x, local.y - frame.minY, frame.maxY - local.y)
    }

    /// The declared handle port nearest a world point within the handle size on screen
    /// (K-1), front-most content first, skipping the edited content and contents that are
    /// not connectable.
    func declaredPort(at world: CGPoint, zoom: CGFloat, editing: ID?) -> NoteEndpoint<ID>? {
        let reach = handleSize / zoom
        let probe = CGRect(x: world.x - reach, y: world.y - reach, width: reach * 2, height: reach * 2)
        for position in index.drawingOrder(index.positions(intersecting: probe)).reversed() {
            let id = index.ids[position]
            guard id != editing else { continue }
            let (contentSource, offset) = source(position)
            guard contentSource.isConnectable(at: offset) else { continue }
            let hit = ports.handles(of: id, frame: index.frames[position], angle: angle(position))
                .map { (name: $0.name, distance: hypot($0.point.x - world.x, $0.point.y - world.y) * zoom) }
                .filter { $0.distance <= handleSize }
                .min { $0.distance < $1.distance }
            if let hit { return NoteEndpoint(id, port: hit.name) }
        }
        return nil
    }

    /// Where a press at a world point starts a draft (CN-7): a declared handle port, else
    /// a `.border` or `.content` start area.
    func start(at world: CGPoint, zoom: CGFloat, editing: ID?) -> NoteEndpoint<ID>? {
        declaredPort(at: world, zoom: zoom, editing: editing) ?? startArea(at: world, zoom: zoom, editing: editing)
    }

    /// A `.border` or `.content` start area at a world point (CN-2), front-most content
    /// first: the source endpoint without a port, or nil.
    func startArea(at world: CGPoint, zoom: CGFloat, editing: ID?) -> NoteEndpoint<ID>? {
        let reach = handleSize / zoom
        if let position = index.topmostPosition(at: world) {
            // The front-most content under the point decides; one behind it is covered.
            return start(position, at: world, reach: reach, editing: editing, inside: true)
        }
        let probe = CGRect(x: world.x - reach, y: world.y - reach, width: reach * 2, height: reach * 2)
        for position in index.drawingOrder(index.positions(intersecting: probe)).reversed() {
            if let endpoint = start(position, at: world, reach: reach, editing: editing, inside: false) {
                return endpoint
            }
        }
        return nil
    }

    private func start(_ position: Int, at world: CGPoint, reach: CGFloat, editing: ID?, inside: Bool) -> NoteEndpoint<ID>? {
        let id = index.ids[position]
        let (contentSource, offset) = source(position)
        guard id != editing, contentSource.isConnectable(at: offset) else { return nil }
        switch contentSource.connectionAreas.start {
        case .ports:
            return nil
        case .content:
            return inside ? NoteEndpoint(id) : nil
        case .border:
            let placement = RotatedFrame(index.frames[position], angle: angle(position))
            return Self.borderDistance(world, of: placement) <= reach ? NoteEndpoint(id) : nil
        }
    }

    /// What a draft from `source` connects to at a world point (CN-2), judged by the rule.
    func target(from source: NoteEndpoint<ID>, at point: CGPoint, zoom: CGFloat) -> InteractionMachine<ID>.ConnectTarget? {
        let reach = handleSize / zoom
        guard let position = index.topmostPosition(at: point) ?? index.drawingOrder(index.positions(intersecting: CGRect(
            x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2
        ))).last else { return nil }
        let id = index.ids[position]
        let frame = index.frames[position]
        let angle = angle(position)
        // The nearest port within reach; a port the content declares comes before the
        // standard ones, which may sit at the same point.
        let inReach = ports.ports(of: id, frame: frame, angle: angle)
            .map { (name: $0.name, distance: hypot($0.point.x - point.x, $0.point.y - point.y), isDeclared: $0.isDeclared) }
            .filter { $0.distance <= reach * 1.5 }
        let port = (inReach.contains { $0.isDeclared } ? inReach.filter(\.isDeclared) : inReach)
            .min { $0.distance < $1.distance }
        switch self.source(position).0.connectionAreas.target {
        case .content:
            break
        case .ports:
            guard port != nil else { return nil }
        case .border:
            guard Self.borderDistance(point, of: RotatedFrame(frame, angle: angle)) <= reach else { return nil }
        }
        let endpoint = NoteEndpoint(id, port: port?.name)
        return .init(endpoint: endpoint, accepted: rule(NoteConnection(source: source, target: endpoint)))
    }
}
