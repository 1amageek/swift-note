import CoreGraphics
import Foundation
import SwiftUI

/// The app's strokes as Ink draws and queries them: each stroke's outline and bounds
/// are built once when it appears, and a uniform grid answers region and point queries
/// (I-Q-1). Strokes are identified by `id` (I-D-6); a stroke's value is not expected to
/// change under the same `id` (an edit is an erase plus an add).
@MainActor
final class InkIndex {

    struct Entry: Sendable {
        let stroke: InkStroke
        let path: Path
        let bounds: CGRect
    }

    static let cellSize: CGFloat = 512

    private(set) var entries: [UUID: Entry] = [:]
    /// Bounds by stroke, apart from `entries`: queries read them every pass and must not
    /// copy whole entries (samples, outline).
    private var boundsByID: [UUID: CGRect] = [:]
    /// The app's order, which is also the drawing order (later strokes on top).
    private(set) var order: [UUID] = []
    private var rank: [UUID: Int] = [:]
    private var grid: [Int64: Set<UUID>] = [:]
    /// Strokes too large for the grid (more than `maximumCellSpan` cells a side); every
    /// query checks them.
    private var large: Set<UUID> = []
    static let maximumCellSpan: Int64 = 1024
    /// Increments on every change.
    private(set) var generation = 0

    var count: Int { order.count }

    /// Brings the index to the app's strokes. Returns the entries that appeared and the
    /// ones that went away. Unchanged input costs one pass over the IDs.
    @discardableResult
    func sync(_ strokes: some RandomAccessCollection<InkStroke>) -> (added: [Entry], removed: [Entry]) {
        if strokes.count == order.count, Self.sameIDs(strokes, order) {
            return ([], [])
        }
        var nextOrder: [UUID] = []
        nextOrder.reserveCapacity(strokes.count)
        var seen = Set<UUID>()
        var added: [Entry] = []
        for stroke in strokes where seen.insert(stroke.id).inserted {
            nextOrder.append(stroke.id)
            if entries[stroke.id] == nil {
                let entry = Entry(stroke: stroke, path: InkOutline.path(for: stroke), bounds: InkOutline.bounds(of: stroke))
                entries[stroke.id] = entry
                boundsByID[stroke.id] = entry.bounds
                insert(stroke.id, bounds: entry.bounds)
                added.append(entry)
            }
        }
        var removed: [Entry] = []
        for id in order where !seen.contains(id) {
            guard let entry = entries.removeValue(forKey: id) else { continue }
            boundsByID[id] = nil
            remove(id, bounds: entry.bounds)
            removed.append(entry)
        }
        order = nextOrder
        rank = Dictionary(uniqueKeysWithValues: nextOrder.enumerated().map { ($1, $0) })
        generation &+= 1
        return (added, removed)
    }

    /// Whether the app's strokes have exactly these IDs in this order, read in place from
    /// contiguous storage (no stroke is copied: this runs whenever the app's body does).
    private static func sameIDs(_ strokes: some RandomAccessCollection<InkStroke>, _ order: [UUID]) -> Bool {
        if let same = strokes.withContiguousStorageIfAvailable({ buffer -> Bool in
            order.withUnsafeBufferPointer { ids in
                for position in 0..<buffer.count where buffer[position].id != ids[position] { return false }
                return true
            }
        }) {
            return same
        }
        var position = 0
        for index in strokes.indices {
            if strokes[index].id != order[position] { return false }
            position += 1
        }
        return true
    }

    /// The given strokes in drawing order (unknown IDs are left out).
    func ordered(_ ids: Set<UUID>) -> [UUID] {
        ids.filter { rank[$0] != nil }.sorted { (rank[$0] ?? 0) < (rank[$1] ?? 0) }
    }

    /// Strokes whose bounds meet `rect`, in drawing order.
    func ids(intersecting rect: CGRect) -> [UUID] {
        var found = Set<UUID>()
        let keys = Self.fitsGrid(rect) ? Self.keys(rect) : Array(grid.keys)
        for key in keys {
            for id in grid[key] ?? [] where boundsByID[id]?.intersects(rect) == true {
                found.insert(id)
            }
        }
        for id in large where boundsByID[id]?.intersects(rect) == true {
            found.insert(id)
        }
        return found.sorted { (rank[$0] ?? 0) < (rank[$1] ?? 0) }
    }

    /// Whether any stroke's bounds meet `rect` (stops at the first).
    func hasStrokes(in rect: CGRect) -> Bool {
        let keys = Self.fitsGrid(rect) ? Self.keys(rect) : Array(grid.keys)
        for key in keys {
            for id in grid[key] ?? [] where boundsByID[id]?.intersects(rect) == true { return true }
        }
        return large.contains { boundsByID[$0]?.intersects(rect) == true }
    }

    /// Strokes whose drawn region comes within `distance` of `point`, in drawing order.
    func ids(near point: CGPoint, within distance: CGFloat) -> [UUID] {
        let probe = CGRect(x: point.x - distance, y: point.y - distance, width: distance * 2, height: distance * 2)
        return ids(intersecting: probe).filter { id in
            guard let entry = entries[id] else { return false }
            return Self.distance(from: point, to: entry.stroke) <= distance
        }
    }

    /// Strokes drawn within `distance` of the segment from `a` to `b` (an eraser's path
    /// between two samples), in drawing order.
    func ids(alongSegmentFrom a: CGPoint, to b: CGPoint, within distance: CGFloat) -> [UUID] {
        let probe = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            .insetBy(dx: -distance, dy: -distance)
        return ids(intersecting: probe).filter { id in
            guard let entry = entries[id] else { return false }
            return Self.distance(fromSegment: a, b, to: entry.stroke) <= distance
        }
    }

    /// Bounds of every stroke; nil when there are none.
    var bounds: CGRect? {
        let union = entries.values.reduce(CGRect.null) { $0.union($1.bounds) }
        return union.isNull ? nil : union
    }

    /// Distance from a point to the edge of a stroke's drawn region (0 inside).
    static func distance(from point: CGPoint, to stroke: InkStroke) -> CGFloat {
        let samples = stroke.samples
        guard let first = samples.first else { return .infinity }
        var best = CGFloat.infinity
        if samples.count == 1 {
            best = hypot(point.x - first.location.x, point.y - first.location.y) - InkOutline.halfWidth(first, kind: stroke.kind, width: stroke.width)
            return max(best, 0)
        }
        for (a, b) in zip(samples, samples.dropFirst()) {
            let half = max(InkOutline.halfWidth(a, kind: stroke.kind, width: stroke.width), InkOutline.halfWidth(b, kind: stroke.kind, width: stroke.width))
            best = min(best, segmentDistance(point, a.location, b.location) - half)
        }
        return max(best, 0)
    }

    /// Distance from a segment to the edge of a stroke's drawn region (0 when they meet).
    static func distance(fromSegment a: CGPoint, _ b: CGPoint, to stroke: InkStroke) -> CGFloat {
        let samples = stroke.samples
        guard let first = samples.first else { return .infinity }
        if samples.count == 1 {
            let half = InkOutline.halfWidth(first, kind: stroke.kind, width: stroke.width)
            return max(segmentDistance(first.location, a, b) - half, 0)
        }
        var best = CGFloat.infinity
        for (p, q) in zip(samples, samples.dropFirst()) {
            let half = max(InkOutline.halfWidth(p, kind: stroke.kind, width: stroke.width), InkOutline.halfWidth(q, kind: stroke.kind, width: stroke.width))
            best = min(best, segmentToSegment(a, b, p.location, q.location) - half)
        }
        return max(best, 0)
    }

    /// Distance between two segments: 0 when they cross, else the nearest endpoint to
    /// the other segment.
    static func segmentToSegment(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGFloat {
        func cross(_ o: CGPoint, _ p: CGPoint, _ q: CGPoint) -> CGFloat { (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x) }
        let d1 = cross(c, d, a), d2 = cross(c, d, b), d3 = cross(a, b, c), d4 = cross(a, b, d)
        if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return 0 }
        return min(segmentDistance(a, c, d), segmentDistance(b, c, d), segmentDistance(c, a, b), segmentDistance(d, a, b))
    }

    private static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func insert(_ id: UUID, bounds: CGRect) {
        guard Self.fitsGrid(bounds) else {
            large.insert(id)
            return
        }
        for key in Self.keys(bounds) { grid[key, default: []].insert(id) }
    }

    private func remove(_ id: UUID, bounds: CGRect) {
        large.remove(id)
        for key in Self.keys(bounds) {
            grid[key]?.remove(id)
            if grid[key]?.isEmpty == true { grid[key] = nil }
        }
    }

    static func fitsGrid(_ rect: CGRect) -> Bool {
        guard !rect.isNull, rect.width.isFinite, rect.height.isFinite else { return false }
        return rect.width / cellSize <= CGFloat(maximumCellSpan) && rect.height / cellSize <= CGFloat(maximumCellSpan)
    }

    static func keys(_ rect: CGRect) -> [Int64] {
        guard !rect.isNull, rect.minX.isFinite, rect.maxX.isFinite, rect.minY.isFinite, rect.maxY.isFinite else { return [] }
        let x0 = Int64(floor(rect.minX / cellSize)), x1 = Int64(floor(rect.maxX / cellSize))
        let y0 = Int64(floor(rect.minY / cellSize)), y1 = Int64(floor(rect.maxY / cellSize))
        // A query rect this large is answered from the grid's occupied cells instead.
        guard x1 - x0 <= maximumCellSpan, y1 - y0 <= maximumCellSpan else { return [] }
        var result: [Int64] = []
        for x in x0...x1 {
            for y in y0...y1 { result.append((x << 32) ^ (y & 0xFFFF_FFFF)) }
        }
        return result
    }
}
