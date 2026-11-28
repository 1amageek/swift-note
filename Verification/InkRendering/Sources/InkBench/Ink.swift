import CoreGraphics
import Foundation
import SwiftUI

/// One measured Pencil sample in world space.
struct InkSample: Sendable {
    var point: CGPoint
    var force: CGFloat
}

struct InkStroke: Sendable {
    var samples: [InkSample]
    var width: CGFloat
    var color: Color
    var bounds: CGRect
}

/// Deterministic generator so every scenario sees the same handwriting-like strokes.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum InkScene {
    /// Strokes laid out like dense handwriting: rows of short wavy strokes of
    /// `samplesPerStroke` samples (Pencil at 240 Hz gives about 240 samples per second of
    /// writing), filling `columns` × rows cells of 40 × 30 pt.
    static func make(count: Int, samplesPerStroke: Int, columns: Int = 40) -> [InkStroke] {
        var rng = SplitMix(state: 42)
        let colors: [Color] = [.black, .blue, .red]
        return (0..<count).map { index in
            let origin = CGPoint(x: CGFloat(index % columns) * 40, y: CGFloat(index / columns) * 30)
            var point = CGPoint(x: origin.x + 4, y: origin.y + 15)
            var angle = Double.random(in: -0.5...0.5, using: &rng)
            var samples: [InkSample] = []
            samples.reserveCapacity(samplesPerStroke)
            var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
            for step in 0..<samplesPerStroke {
                angle += Double.random(in: -0.6...0.6, using: &rng)
                let speed = 32.0 / Double(samplesPerStroke)
                point.x += CGFloat(cos(angle) * speed) + 32 / CGFloat(samplesPerStroke)
                point.y += CGFloat(sin(angle) * speed * 1.5)
                point.y = min(max(point.y, origin.y + 2), origin.y + 28)
                let force = 0.4 + 0.6 * sin(Double(step) / Double(samplesPerStroke) * .pi)
                samples.append(InkSample(point: point, force: CGFloat(force)))
                minX = min(minX, point.x); minY = min(minY, point.y); maxX = max(maxX, point.x); maxY = max(maxY, point.y)
            }
            let width = CGFloat([1.5, 2.5, 4][index % 3])
            return InkStroke(
                samples: samples, width: width, color: colors[index % colors.count],
                bounds: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -width, dy: -width)
            )
        }
    }
}

/// Variable-width outline of a stroke: offsets each sample by half its pressure width
/// along the normal, joins the two sides, and rounds the ends. Midpoint quadratic
/// smoothing on each side.
enum InkOutline {
    static func path(_ stroke: InkStroke) -> Path {
        var path = Path()
        append(stroke, to: &path)
        return path
    }

    static func append(_ stroke: InkStroke, to path: inout Path) {
        let samples = stroke.samples
        guard samples.count > 1 else {
            if let only = samples.first {
                let r = stroke.width * only.force / 2
                path.addEllipse(in: CGRect(x: only.point.x - r, y: only.point.y - r, width: r * 2, height: r * 2))
            }
            return
        }
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        left.reserveCapacity(samples.count)
        right.reserveCapacity(samples.count)
        for index in samples.indices {
            let previous = samples[max(index - 1, 0)].point
            let next = samples[min(index + 1, samples.count - 1)].point
            var dx = next.x - previous.x, dy = next.y - previous.y
            let length = max((dx * dx + dy * dy).squareRoot(), 0.0001)
            dx /= length; dy /= length
            let half = stroke.width * (0.3 + 0.7 * samples[index].force) / 2
            let p = samples[index].point
            left.append(CGPoint(x: p.x - dy * half, y: p.y + dx * half))
            right.append(CGPoint(x: p.x + dy * half, y: p.y - dx * half))
        }
        smooth(left, move: true, to: &path)
        let endHalf = stroke.width * (0.3 + 0.7 * samples[samples.count - 1].force) / 2
        path.addArc(center: samples[samples.count - 1].point, radius: endHalf,
                    startAngle: angle(samples[samples.count - 1].point, left[left.count - 1]),
                    endAngle: angle(samples[samples.count - 1].point, right[right.count - 1]), clockwise: true)
        smooth(right.reversed(), move: false, to: &path)
        let startHalf = stroke.width * (0.3 + 0.7 * samples[0].force) / 2
        path.addArc(center: samples[0].point, radius: startHalf,
                    startAngle: angle(samples[0].point, right[0]), endAngle: angle(samples[0].point, left[0]), clockwise: true)
        path.closeSubpath()
    }

    private static func angle(_ center: CGPoint, _ point: CGPoint) -> Angle {
        .radians(atan2(point.y - center.y, point.x - center.x))
    }

    private static func smooth(_ points: some Collection<CGPoint>, move: Bool, to path: inout Path) {
        let points = Array(points)
        if move { path.move(to: points[0]) } else { path.addLine(to: points[0]) }
        guard points.count > 2 else {
            path.addLine(to: points[points.count - 1])
            return
        }
        for index in 1..<(points.count - 1) {
            let mid = CGPoint(x: (points[index].x + points[index + 1].x) / 2, y: (points[index].y + points[index + 1].y) / 2)
            path.addQuadCurve(to: mid, control: points[index])
        }
        path.addLine(to: points[points.count - 1])
    }
}

/// Uniform grid over stroke bounds, for culling to the visible region.
struct InkGrid {
    let cell: CGFloat
    var buckets: [Int64: [Int]] = [:]

    init(strokes: [InkStroke], cell: CGFloat = 256) {
        self.cell = cell
        for (index, stroke) in strokes.enumerated() {
            for key in keys(stroke.bounds) { buckets[key, default: []].append(index) }
        }
    }

    func keys(_ rect: CGRect) -> [Int64] {
        let x0 = Int64(floor(rect.minX / cell)), x1 = Int64(floor(rect.maxX / cell))
        let y0 = Int64(floor(rect.minY / cell)), y1 = Int64(floor(rect.maxY / cell))
        var result: [Int64] = []
        for x in x0...x1 { for y in y0...y1 { result.append((x << 32) ^ (y & 0xFFFF_FFFF)) } }
        return result
    }

    func query(_ rect: CGRect, strokes: [InkStroke]) -> [Int] {
        var seen = Set<Int>()
        var result: [Int] = []
        for key in keys(rect) {
            for index in buckets[key] ?? [] where seen.insert(index).inserted && strokes[index].bounds.intersects(rect) {
                result.append(index)
            }
        }
        return result.sorted()
    }
}

/// Raster cost of one dense 512 pt tile at a pixel scale, off the main thread.
enum TileCost {
    static func measure(strokes: [InkStroke], scale: CGFloat) -> (ms: Double, strokes: Int, bytes: Int) {
        let grid = InkGrid(strokes: strokes, cell: 512)
        let rect = CGRect(x: 512, y: 512, width: 512, height: 512)
        let indices = grid.query(rect, strokes: strokes)
        let outlines = indices.map { InkOutline.path(strokes[$0]).cgPath }
        let pixels = Int(512 * scale)
        var best = Double.infinity
        for _ in 0..<5 {
            let start = CFAbsoluteTimeGetCurrent()
            guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { break }
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            for (index, outline) in zip(indices, outlines) {
                context.addPath(outline)
                context.setFillColor(gray: index % 3 == 0 ? 0 : 0.3, alpha: 1)
                context.fillPath()
            }
            _ = context.makeImage()
            best = min(best, (CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        return (best, indices.count, pixels * pixels * 4)
    }
}
