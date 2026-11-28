import CoreGraphics
import Foundation
import SwiftUI

/// Raster tiles of committed ink (I-R-1..I-R-7), owned by the main actor. A pass asks
/// for a plan of the visible region: tile images where they are current, the nearest
/// other level while a tile is missing, vector drawing where no image exists or strokes
/// were erased since the image, and the strokes added since an image as vectors on top.
/// Missing and outdated visible tiles are rasterized off the main actor, at most
/// `maximumConcurrentRenders` at a time, most recently needed first.
@MainActor
final class InkTileCache {

    struct Tile {
        var image: CGImage?
        /// Strokes added since `image` was rendered (drawn as vectors on top).
        var pendingAdds: Set<UUID> = []
        /// A stroke was removed since `image` was rendered (the region is drawn as vectors).
        var staleRemoval = false
        var rendering = false
        /// Changes that arrive while the tile renders: the job does not draw them, so they
        /// stay pending when it lands. Until then the old image and every pending change
        /// keep being drawn, so nothing goes missing during a render.
        var inFlightAdds: Set<UUID> = []
        var inFlightRemoval = false
        var failed = false
        var lastUsed = 0

        var isCurrent: Bool { image != nil && pendingAdds.isEmpty && !staleRemoval }
    }

    /// What one pass draws.
    struct Plan {
        var images: [(image: CGImage, rect: CGRect, clip: CGRect?)] = []
        var vectorRegions: [CGRect] = []
        var pending: Set<UUID> = []
    }

    static let maximumConcurrentRenders = 2

    private(set) var tiles: [InkTileKey: Tile] = [:]
    let maximumTiles: Int
    private(set) var displayScale: CGFloat = 2
    private(set) var colorScheme: ColorScheme = .light
    /// Bumped by every reset, so renders of an older configuration are dropped.
    private var epoch = 0
    private var pass = 0
    private var running = 0
    private var queue: [InkTileKey] = []
    /// Called when a tile lands (the pass should redraw).
    var onTileRendered: (@MainActor () -> Void)?
    /// Called when a tile cannot be rasterized; it keeps being drawn as vectors.
    var onFailure: (@MainActor (InkRasterError) -> Void)?

    init(maximumTiles: Int) {
        self.maximumTiles = max(maximumTiles, 8)
    }

    var renderingCount: Int { running }

    /// Tiles depend on the display scale and the appearance (adaptive colors).
    func configure(displayScale: CGFloat, colorScheme: ColorScheme) {
        let scale = max(displayScale, 1)
        guard scale != self.displayScale || colorScheme != self.colorScheme else { return }
        self.displayScale = scale
        self.colorScheme = colorScheme
        tiles.removeAll()
        queue.removeAll()
        epoch &+= 1
        running = 0
    }

    /// Marks rendered tiles that the changes touch (I-R-6).
    func noteChanges(added: [InkIndex.Entry], removed: [InkIndex.Entry]) {
        guard !added.isEmpty || !removed.isEmpty else { return }
        for key in Array(tiles.keys) {
            guard var tile = tiles[key], tile.image != nil || tile.rendering else { continue }
            let rect = InkTiling.rect(key, displayScale: displayScale)
            for entry in added where entry.bounds.intersects(rect) {
                tile.pendingAdds.insert(entry.stroke.id)
                if tile.rendering { tile.inFlightAdds.insert(entry.stroke.id) }
            }
            for entry in removed where entry.bounds.intersects(rect) {
                tile.staleRemoval = true
                if tile.rendering { tile.inFlightRemoval = true }
                tile.pendingAdds.remove(entry.stroke.id)
                tile.inFlightAdds.remove(entry.stroke.id)
            }
            tiles[key] = tile
        }
    }

    /// The drawing plan for `visible` at `zoom`, and render requests for its tiles.
    func plan(visible: CGRect, zoom: CGFloat, index: InkIndex) -> Plan {
        pass &+= 1
        var plan = Plan()
        let level = InkTiling.level(forZoom: zoom)
        guard let keys = InkTiling.keys(covering: visible, level: level, displayScale: displayScale) else {
            plan.vectorRegions = [visible]
            return plan
        }
        var wanted: [InkTileKey] = []
        for key in keys {
            let rect = InkTiling.rect(key, displayScale: displayScale)
            if tiles[key]?.image == nil, !index.hasStrokes(in: rect) {
                continue
            }
            touch(key)
            if let tile = tiles[key], let image = tile.image, !tile.staleRemoval {
                plan.images.append((image, rect, nil))
                plan.pending.formUnion(tile.pendingAdds)
                if !tile.pendingAdds.isEmpty { wanted.append(key) }
                continue
            }
            wanted.append(key)
            if !fallback(for: key, rect: rect, into: &plan) {
                plan.vectorRegions.append(rect)
            }
        }
        // Only what this pass shows is rendered next; work for regions scrolled away is
        // dropped (it is asked again if they return). Rendering a ring ahead of a pan was
        // measured on iPad and did not reduce long frames while it doubled main-thread
        // work for render jobs.
        queue = wanted.filter { key in
            guard let tile = tiles[key] else { return true }
            return !tile.rendering && !tile.failed && !tile.isCurrent
        }
        pump(index: index)
        evict()
        return plan
    }

    /// Draws a missing tile from a coarser level (scaled up, at most 2^n magnified) or
    /// from its four finer tiles; false when neither exists.
    private func fallback(for key: InkTileKey, rect: CGRect, into plan: inout Plan) -> Bool {
        for levels in 1...(key.level - InkTiling.minimumLevel) where levels <= 3 {
            let parent = InkTiling.parent(of: key, levels: levels)
            if let tile = tiles[parent], let image = tile.image, !tile.staleRemoval {
                touch(parent)
                plan.images.append((image, InkTiling.rect(parent, displayScale: displayScale), rect))
                plan.pending.formUnion(tile.pendingAdds)
                return true
            }
        }
        guard key.level < InkTiling.maximumLevel else { return false }
        let children = InkTiling.children(of: key)
        let usable = children.compactMap { child -> (InkTileKey, Tile)? in
            guard let tile = tiles[child], tile.image != nil, !tile.staleRemoval else { return nil }
            return (child, tile)
        }
        guard usable.count == children.count else { return false }
        for (child, tile) in usable {
            touch(child)
            if let image = tile.image {
                plan.images.append((image, InkTiling.rect(child, displayScale: displayScale), nil))
            }
            plan.pending.formUnion(tile.pendingAdds)
        }
        return true
    }

    private func touch(_ key: InkTileKey) {
        tiles[key, default: Tile()].lastUsed = pass
    }

    private func pump(index: InkIndex) {
        while running < Self.maximumConcurrentRenders, !queue.isEmpty {
            let key = queue.removeFirst()
            guard var tile = tiles[key], !tile.rendering else { continue }
            let rect = InkTiling.rect(key, displayScale: displayScale)
            let scheme = colorScheme
            let items = index.ids(intersecting: rect).compactMap { id -> (path: Path, color: CGColor)? in
                guard let entry = index.entries[id] else { return nil }
                return (entry.path, entry.stroke.color.cgColor(in: scheme))
            }
            tile.rendering = true
            tile.inFlightAdds = []
            tile.inFlightRemoval = false
            let previous = tile.image
            tiles[key] = tile
            running += 1
            let job = InkTileJob(key: key, rect: rect, pixels: InkTiling.tilePixels, items: items)
            let epoch = self.epoch
            Task.detached(priority: .userInitiated) { [weak self] in
                let result: Result<CGImage, InkRasterError>
                do {
                    result = .success(try InkRasterizer.render(job))
                } catch let error as InkRasterError {
                    result = .failure(error)
                } catch {
                    result = .failure(.imageUnavailable)
                }
                await self?.land(job.key, result: result, epoch: epoch, previous: previous, index: index)
            }
        }
    }

    private func land(_ key: InkTileKey, result: Result<CGImage, InkRasterError>, epoch: Int, previous: CGImage?, index: InkIndex) {
        guard epoch == self.epoch else { return }
        running = max(running - 1, 0)
        if var tile = tiles[key] {
            tile.rendering = false
            switch result {
            case .success(let image):
                tile.image = image
                tile.pendingAdds = tile.inFlightAdds
                tile.staleRemoval = tile.inFlightRemoval
            case .failure(let error):
                tile.image = previous
                tile.failed = true
                // Drawn as vectors from now on: the image misses the changes.
                tile.staleRemoval = true
                onFailure?(error)
            }
            tile.inFlightAdds = []
            tile.inFlightRemoval = false
            tiles[key] = tile
        }
        onTileRendered?()
        pump(index: index)
    }

    /// Keeps at most `maximumTiles`, dropping the least recently drawn (I-R-7); tiles
    /// used by this pass or rendering stay.
    private func evict() {
        guard tiles.count > maximumTiles else { return }
        let removable = tiles.filter { !$0.value.rendering && $0.value.lastUsed < pass }
            .sorted { $0.value.lastUsed < $1.value.lastUsed }
        for (key, _) in removable.prefix(tiles.count - maximumTiles) {
            tiles[key] = nil
        }
    }
}
