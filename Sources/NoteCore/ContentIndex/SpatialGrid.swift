import CoreGraphics

/// Uniform grid over world space that answers "which frames intersect this rectangle"
/// in time proportional to the covered cells and the matches, instead of the total
/// number of frames.
///
/// Items are referred to by their position in the frame array the grid was built
/// from. A query returns exactly the positions whose frames intersect the query
/// rectangle (`CGRect.intersects`), in ascending order.
struct SpatialGrid {

    private struct Cell: Hashable {
        let x: Int32
        let y: Int32
    }

    /// Items covering more cells than this are kept in a separate list that every
    /// query scans, so one huge frame cannot make insertion or queries quadratic.
    static let maxCellsPerItem = 64

    let cellSize: CGFloat
    private var cells: [Cell: [Int32]] = [:]
    private var oversized: [Int32] = []
    private var marks: [UInt32] = []
    private var stamp: UInt32 = 0

    init(cellSize: CGFloat) {
        precondition(cellSize.isFinite && cellSize > 0, "SpatialGrid cell size must be finite and positive")
        self.cellSize = cellSize
    }

    /// Rebuilds the grid for `frames`. Every frame must be finite.
    mutating func rebuild(frames: [CGRect]) {
        cells.removeAll(keepingCapacity: true)
        oversized.removeAll(keepingCapacity: true)
        marks = Array(repeating: 0, count: frames.count)
        stamp = 0
        for (position, frame) in frames.enumerated() {
            let range = cellRange(of: frame)
            let count = Int64(range.maxX - range.minX + 1) * Int64(range.maxY - range.minY + 1)
            let item = Int32(position)
            if count > Int64(Self.maxCellsPerItem) {
                oversized.append(item)
                continue
            }
            for y in range.minY...range.maxY {
                for x in range.minX...range.maxX {
                    cells[Cell(x: x, y: y), default: []].append(item)
                }
            }
        }
    }

    /// Moves one item from the cells of `old` to those of `new`; the caller updates the
    /// frame array it queries with. Cost is proportional to the cells the two frames cover.
    mutating func move(_ position: Int, from old: CGRect, to new: CGRect) {
        let item = Int32(position)
        remove(item, frame: old)
        insert(item, frame: new)
    }

    private mutating func insert(_ item: Int32, frame: CGRect) {
        let range = cellRange(of: frame)
        let count = Int64(range.maxX - range.minX + 1) * Int64(range.maxY - range.minY + 1)
        if count > Int64(Self.maxCellsPerItem) {
            oversized.append(item)
            return
        }
        for y in range.minY...range.maxY {
            for x in range.minX...range.maxX {
                cells[Cell(x: x, y: y), default: []].append(item)
            }
        }
    }

    private mutating func remove(_ item: Int32, frame: CGRect) {
        let range = cellRange(of: frame)
        let count = Int64(range.maxX - range.minX + 1) * Int64(range.maxY - range.minY + 1)
        if count > Int64(Self.maxCellsPerItem) {
            oversized.removeAll { $0 == item }
            return
        }
        for y in range.minY...range.maxY {
            for x in range.minX...range.maxX {
                let cell = Cell(x: x, y: y)
                guard var bucket = cells[cell] else { continue }
                bucket.removeAll { $0 == item }
                cells[cell] = bucket.isEmpty ? nil : bucket
            }
        }
    }

    /// Positions of `frames` that intersect `rect`, ascending. `frames` must be the
    /// array the grid was last rebuilt from.
    mutating func query(_ rect: CGRect, frames: [CGRect]) -> [Int] {
        guard !rect.isNull, !rect.isEmpty, rect.minX.isFinite, rect.minY.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite else { return [] }
        nextStamp()
        var result: [Int] = []
        let range = cellRange(of: rect)
        let covered = Int64(range.maxX - range.minX + 1) * Int64(range.maxY - range.minY + 1)
        if covered > Int64(cells.count) {
            // Zoomed far out: visiting occupied cells is cheaper than visiting covered ones.
            for bucket in cells.values {
                collect(bucket, rect: rect, frames: frames, into: &result)
            }
        } else {
            for y in range.minY...range.maxY {
                for x in range.minX...range.maxX {
                    if let bucket = cells[Cell(x: x, y: y)] {
                        collect(bucket, rect: rect, frames: frames, into: &result)
                    }
                }
            }
        }
        collect(oversized, rect: rect, frames: frames, into: &result)
        result.sort()
        return result
    }

    private mutating func collect(_ bucket: [Int32], rect: CGRect, frames: [CGRect], into result: inout [Int]) {
        for item in bucket {
            let position = Int(item)
            guard marks[position] != stamp else { continue }
            marks[position] = stamp
            if frames[position].intersects(rect) {
                result.append(position)
            }
        }
    }

    private mutating func nextStamp() {
        if stamp == UInt32.max {
            for position in marks.indices { marks[position] = 0 }
            stamp = 0
        }
        stamp += 1
    }

    private func cellRange(of rect: CGRect) -> (minX: Int32, minY: Int32, maxX: Int32, maxY: Int32) {
        (cell(rect.minX), cell(rect.minY), cell(rect.maxX), cell(rect.maxY))
    }

    /// Cell coordinate of a finite world coordinate, clamped so that range arithmetic
    /// cannot overflow.
    private func cell(_ value: CGFloat) -> Int32 {
        let limit = CGFloat(Int32.max / 4)
        let scaled = (value / cellSize).rounded(.down)
        return Int32(min(max(scaled, -limit), limit))
    }
}
