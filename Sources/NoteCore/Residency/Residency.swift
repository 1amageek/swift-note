import CoreGraphics

/// Decides which contents keep a SwiftUI symbol.
///
/// - Resident: contents inside the residency band. A content becomes resident when it
///   intersects the enter rectangle and stays resident until it leaves the leave
///   rectangle (hysteresis).
/// - Ready: resident contents that have been admitted. Only ready contents are placed in
///   the Canvas symbols, so view creation is bounded by the band and by `admissions`
///   per pass.
@MainActor
final class Residency<ID: Hashable & Sendable> {

    private(set) var resident: Set<ID> = []
    /// Symbol list in stable order: admitted contents are appended, departed ones removed.
    private(set) var ready: [ID] = []
    private(set) var readySet: Set<ID> = []
    /// Resident contents still waiting for admission after the last pass.
    private(set) var pendingCount = 0
    /// Increments on every pass.
    private(set) var generation = 0

    /// Runs one pass and returns the positions of visible contents in data order.
    ///
    /// - Parameters:
    ///   - leaveBand: positions whose frames intersect `leaveRect`, in data order.
    ///   - enterRect: must be contained in the leave rectangle used for `leaveBand`.
    ///   - visibleRect: must be contained in `enterRect`.
    func update(
        ids: [ID],
        frames: [CGRect],
        leaveBand: [Int],
        enterRect: CGRect,
        visibleRect: CGRect,
        admissions: Int
    ) -> [Int] {
        var nextResident = Set<ID>(minimumCapacity: leaveBand.count)
        var residentPositions: [Int] = []
        var visible: [Int] = []
        residentPositions.reserveCapacity(leaveBand.count)
        for position in leaveBand {
            let id = ids[position]
            let frame = frames[position]
            guard resident.contains(id) || frame.intersects(enterRect) else { continue }
            nextResident.insert(id)
            residentPositions.append(position)
            if frame.intersects(visibleRect) {
                visible.append(position)
            }
        }

        if ready.contains(where: { !nextResident.contains($0) }) {
            ready.removeAll { !nextResident.contains($0) }
            readySet = Set(ready)
        }

        var candidates: [(position: Int, isVisible: Bool, distance: CGFloat)] = []
        let center = CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        for position in residentPositions where !readySet.contains(ids[position]) {
            let frame = frames[position]
            let dx = frame.midX - center.x
            let dy = frame.midY - center.y
            candidates.append((position, frame.intersects(visibleRect), dx * dx + dy * dy))
        }
        if !candidates.isEmpty {
            candidates.sort { lhs, rhs in
                if lhs.isVisible != rhs.isVisible { return lhs.isVisible }
                return lhs.distance < rhs.distance
            }
            let admitted = candidates.prefix(max(1, admissions))
            for candidate in admitted {
                let id = ids[candidate.position]
                ready.append(id)
                readySet.insert(id)
            }
            pendingCount = candidates.count - admitted.count
        } else {
            pendingCount = 0
        }

        resident = nextResident
        generation &+= 1
        return visible
    }
}
