import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import NoteInk

@Suite("Ink tiles")
@MainActor
struct InkTileTests {

    @Test("Levels follow the zoom in powers of two; tiles keep their pixel size (I-R-2)", .timeLimit(.minutes(1)))
    func levels() {
        #expect(InkTiling.level(forZoom: 1) == 0)
        #expect(InkTiling.level(forZoom: 1.01) == 1)
        #expect(InkTiling.level(forZoom: 2) == 1)
        #expect(InkTiling.level(forZoom: 0.5) == -1)
        #expect(InkTiling.level(forZoom: 0.3) == -1)
        #expect(InkTiling.level(forZoom: 0.24) == -2)
        #expect(InkTiling.level(forZoom: 0.0001) == InkTiling.minimumLevel)
        #expect(InkTiling.level(forZoom: 100) == InkTiling.maximumLevel)
        #expect(InkTiling.worldSize(level: 0, displayScale: 2) == 256)
        #expect(InkTiling.worldSize(level: -1, displayScale: 2) == 512)
        let keys = InkTiling.keys(covering: CGRect(x: -10, y: 0, width: 300, height: 100), level: 0, displayScale: 2)
        #expect(keys == [InkTileKey(level: 0, x: -1, y: 0), InkTileKey(level: 0, x: 0, y: 0), InkTileKey(level: 0, x: 1, y: 0)])
        #expect(InkTiling.parent(of: InkTileKey(level: 0, x: -1, y: 3)) == InkTileKey(level: -1, x: -1, y: 1))
        #expect(InkTiling.children(of: InkTileKey(level: 0, x: 1, y: 0)).contains(InkTileKey(level: 1, x: 3, y: 1)))
    }

    static func stroke(_ y: CGFloat, color: InkColor = InkColor(red: 0, green: 0, blue: 0)) -> InkStroke {
        InkOutlineTests.line(from: CGPoint(x: 10, y: y), to: CGPoint(x: 200, y: y))
            .with(color: color)
    }

    /// Waits until no tile is rendering.
    static func settle(_ cache: InkTileCache) async {
        for _ in 0..<200 where cache.renderingCount > 0 {
            do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
        }
    }

    @Test("A missing tile draws as vectors and is rendered; then it draws as an image (I-R-1, I-R-3)", .timeLimit(.minutes(1)))
    func renderAndUse() async {
        let index = InkIndex(), cache = InkTileCache(maximumTiles: 32)
        cache.configure(displayScale: 2, colorScheme: .light)
        index.sync([Self.stroke(50)])
        var plan = cache.plan(visible: CGRect(x: 0, y: 0, width: 250, height: 250), zoom: 1, index: index)
        #expect(plan.images.isEmpty && plan.vectorRegions.count == 1, "nothing rendered yet: vectors, never blank")
        await Self.settle(cache)
        plan = cache.plan(visible: CGRect(x: 0, y: 0, width: 250, height: 250), zoom: 1, index: index)
        #expect(plan.images.count == 1 && plan.vectorRegions.isEmpty)
        let image = plan.images[0].image
        #expect(image.width == InkTiling.tilePixels)
        // The stroke at y 50 is dark in the tile at pixel row 100 (2 px per point).
        #expect(Self.alpha(image, x: 200, y: 100) > 200)
        #expect(Self.alpha(image, x: 200, y: 300) == 0)
    }

    @Test("Added strokes draw on top until the tile is rendered again; an erase redraws the region as vectors (I-R-5, I-R-6)", .timeLimit(.minutes(1)))
    func changes() async {
        let index = InkIndex(), cache = InkTileCache(maximumTiles: 32)
        cache.configure(displayScale: 2, colorScheme: .light)
        let a = Self.stroke(50), b = Self.stroke(120)
        index.sync([a])
        let visible = CGRect(x: 0, y: 0, width: 250, height: 250)
        _ = cache.plan(visible: visible, zoom: 1, index: index)
        await Self.settle(cache)
        let changes = index.sync([a, b])
        cache.noteChanges(added: changes.added, removed: changes.removed)
        var plan = cache.plan(visible: visible, zoom: 1, index: index)
        #expect(plan.images.count == 1 && plan.pending == [b.id], "the old image plus b as a vector")
        #expect(cache.renderingCount == 1)
        plan = cache.plan(visible: visible, zoom: 1, index: index)
        #expect(plan.pending == [b.id], "while the tile re-renders, b is still drawn (never missing)")
        await Self.settle(cache)
        plan = cache.plan(visible: visible, zoom: 1, index: index)
        #expect(plan.pending.isEmpty && plan.images.count == 1)
        let removal = index.sync([b])
        cache.noteChanges(added: removal.added, removed: removal.removed)
        plan = cache.plan(visible: visible, zoom: 1, index: index)
        #expect(plan.images.isEmpty && plan.vectorRegions.count == 1, "the image still has a: the region is drawn as vectors")
        await Self.settle(cache)
        plan = cache.plan(visible: visible, zoom: 1, index: index)
        #expect(plan.images.count == 1 && Self.alpha(plan.images[0].image, x: 200, y: 100) == 0, "a is gone from the new image")
    }

    @Test("A level change draws the previous level scaled until the new one lands; nothing is blank (I-R-3)", .timeLimit(.minutes(1)))
    func levelFallback() async {
        let index = InkIndex(), cache = InkTileCache(maximumTiles: 64)
        cache.configure(displayScale: 2, colorScheme: .light)
        index.sync([Self.stroke(50)])
        _ = cache.plan(visible: CGRect(x: 0, y: 0, width: 250, height: 250), zoom: 1, index: index)
        await Self.settle(cache)
        // Zoom in to 2: level 1 tiles are 128 pt; the level 0 tile stands in.
        let plan = cache.plan(visible: CGRect(x: 0, y: 0, width: 125, height: 125), zoom: 2, index: index)
        #expect(!plan.images.isEmpty && plan.vectorRegions.isEmpty)
        #expect(plan.images.allSatisfy { $0.clip != nil }, "the coarser tile is clipped to the missing one")
    }

    @Test("The cache keeps at most its bound, dropping the least recently drawn (I-R-7)", .timeLimit(.minutes(1)))
    func eviction() async {
        let index = InkIndex(), cache = InkTileCache(maximumTiles: 8)
        cache.configure(displayScale: 2, colorScheme: .light)
        index.sync((0..<40).map { InkOutlineTests.line(from: CGPoint(x: CGFloat($0) * 256 + 10, y: 10), to: CGPoint(x: CGFloat($0) * 256 + 100, y: 10)) })
        for column in 0..<40 {
            _ = cache.plan(visible: CGRect(x: CGFloat(column) * 256, y: 0, width: 250, height: 250), zoom: 1, index: index)
            await Self.settle(cache)
        }
        #expect(cache.tiles.count <= 8)
        // A new appearance drops every tile (adaptive colors).
        cache.configure(displayScale: 2, colorScheme: .dark)
        #expect(cache.tiles.isEmpty)
    }

    @Test("Given strokes render without a layer, with their bounds; bad regions are refused (I-R-9)", .timeLimit(.minutes(1)))
    func exportStrokes() async throws {
        // A stroke along y = 50 from x 10 to 200, 10 wide.
        let strokes = [Self.stroke(50)]
        let bounds = try #require(InkLayer.bounds(of: strokes))
        #expect(bounds.minX < 10 && bounds.maxX > 200 && bounds.minY < 50 && bounds.maxY > 50)
        #expect(InkLayer.bounds(of: [InkStroke]()) == nil)
        let image = try await InkLayer.image(of: strokes, in: CGRect(x: 0, y: 0, width: 240, height: 100), scale: 2)
        #expect(image.width == 480 && image.height == 200)
        #expect(Self.alpha(image, x: 200, y: 100) > 200, "on the stroke")
        #expect(Self.alpha(image, x: 200, y: 180) == 0, "off the stroke")
        let elsewhere = try await InkLayer.image(of: strokes, in: CGRect(x: 0, y: 500, width: 100, height: 100), scale: 1)
        #expect(Self.alpha(elsewhere, x: 50, y: 50) == 0, "a region without the stroke is empty")
        await #expect(throws: InkRasterError.invalidSize) {
            try await InkLayer.image(of: strokes, in: CGRect(x: 0, y: 0, width: 0, height: 10), scale: 2)
        }
        await #expect(throws: InkRasterError.invalidSize) {
            try await InkLayer.image(of: strokes, in: CGRect(x: 0, y: 0, width: 10, height: 10), scale: .infinity)
        }
    }

    static func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel[3]
    }
}

extension InkStroke {
    func with(color: InkColor) -> InkStroke {
        InkStroke(id: id, kind: kind, color: color, width: width, samples: samples)
    }
}
