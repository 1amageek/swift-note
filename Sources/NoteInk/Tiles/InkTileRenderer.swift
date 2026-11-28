import CoreGraphics
import SwiftUI

/// Rasterizes one tile off the main actor (I-R-3): fills each stroke outline, in drawing
/// order, into a bitmap of the tile's pixels. Everything it touches is a value.
struct InkTileJob: Sendable {
    let key: InkTileKey
    /// World rectangle of the tile.
    let rect: CGRect
    let pixels: Int
    let items: [(path: Path, color: CGColor)]
}

/// Failures of rasterization; the tile stays missing and the pass keeps its fallback.
public enum InkRasterError: Error, Equatable, Sendable {
    case invalidSize
    case contextUnavailable
    case imageUnavailable
}

enum InkRasterizer {

    /// Draws `items` (world-space outlines) for the world `rect` into a `pixels` square or
    /// rectangle image, y down, sRGB, premultiplied alpha.
    static func render(_ items: [(path: Path, color: CGColor)], rect: CGRect, pixelWidth: Int, pixelHeight: Int) throws -> CGImage {
        guard pixelWidth > 0, pixelHeight > 0, rect.width > 0, rect.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw InkRasterError.invalidSize }
        guard let context = CGContext(
            data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw InkRasterError.contextUnavailable }
        context.setShouldAntialias(true)
        // World y down → bitmap: flip, scale to pixels, move the rect's origin to 0.
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: CGFloat(pixelWidth) / rect.width, y: -CGFloat(pixelHeight) / rect.height)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        for item in items where item.path.boundingRect.intersects(rect) {
            context.addPath(item.path.cgPath)
            context.setFillColor(item.color)
            context.fillPath(using: .winding)
        }
        guard let image = context.makeImage() else { throw InkRasterError.imageUnavailable }
        return image
    }

    static func render(_ job: InkTileJob) throws -> CGImage {
        try render(job.items, rect: job.rect, pixelWidth: job.pixels, pixelHeight: job.pixels)
    }
}
