import CoreGraphics
import Foundation

/// A raster tile of committed ink: level `level` covers world squares of
/// `worldSize(level:displayScale:)` at grid position (`x`, `y`).
struct InkTileKey: Hashable, Sendable {
    let level: Int
    let x: Int
    let y: Int
}

/// Tile levels of detail (I-R-2): a level's pixels per world point are the display
/// scale times 2^level, where the level is the smallest power of two not below the zoom
/// (clamped), so a tile is drawn at most 2× magnified when its level is missing and is
/// sharp when the viewport is still. Every tile has the same pixel size.
enum InkTiling {
    /// Pixels on a side of every tile.
    static let tilePixels = 512
    static let minimumLevel = -6
    static let maximumLevel = 4

    static func level(forZoom zoom: CGFloat) -> Int {
        guard zoom.isFinite, zoom > 0 else { return 0 }
        let level = Int(ceil(log2(zoom) - 1e-9))
        return min(max(level, minimumLevel), maximumLevel)
    }

    static func pixelsPerWorldPoint(level: Int, displayScale: CGFloat) -> CGFloat {
        max(displayScale, 1) * pow(2, CGFloat(level))
    }

    static func worldSize(level: Int, displayScale: CGFloat) -> CGFloat {
        CGFloat(tilePixels) / pixelsPerWorldPoint(level: level, displayScale: displayScale)
    }

    static func rect(_ key: InkTileKey, displayScale: CGFloat) -> CGRect {
        let size = worldSize(level: key.level, displayScale: displayScale)
        return CGRect(x: CGFloat(key.x) * size, y: CGFloat(key.y) * size, width: size, height: size)
    }

    /// Tiles of `level` that cover `rect`, row by row; nil when there would be more than
    /// `limit` (a degenerate viewport).
    static func keys(covering rect: CGRect, level: Int, displayScale: CGFloat, limit: Int = 4096) -> [InkTileKey]? {
        guard !rect.isNull, rect.minX.isFinite, rect.maxX.isFinite, rect.minY.isFinite, rect.maxY.isFinite else { return [] }
        let size = worldSize(level: level, displayScale: displayScale)
        let x0 = Int(floor(rect.minX / size)), x1 = Int(floor((rect.maxX - 1e-9) / size))
        let y0 = Int(floor(rect.minY / size)), y1 = Int(floor((rect.maxY - 1e-9) / size))
        guard x1 >= x0, y1 >= y0 else { return [] }
        guard (x1 - x0 + 1) * (y1 - y0 + 1) <= limit else { return nil }
        var keys: [InkTileKey] = []
        for y in y0...y1 {
            for x in x0...x1 { keys.append(InkTileKey(level: level, x: x, y: y)) }
        }
        return keys
    }

    /// The tile of a coarser level that contains this tile.
    static func parent(of key: InkTileKey, levels: Int = 1) -> InkTileKey {
        let factor = 1 << levels
        return InkTileKey(level: key.level - levels, x: floorDivide(key.x, factor), y: floorDivide(key.y, factor))
    }

    /// The four tiles of the next finer level inside this tile.
    static func children(of key: InkTileKey) -> [InkTileKey] {
        [(0, 0), (1, 0), (0, 1), (1, 1)].map { InkTileKey(level: key.level + 1, x: key.x * 2 + $0.0, y: key.y * 2 + $0.1) }
    }

    private static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        value >= 0 ? value / divisor : -((-value + divisor - 1) / divisor)
    }
}
