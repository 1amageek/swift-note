import CoreGraphics
import Foundation
import SwiftUI

/// The geometry of erasing (Ink SPEC 4.1): the eraser's region as discs, the parameter
/// ranges of a stroke it touches, and the pieces left of a stroke. A parameter `t` is a
/// sample index plus a fraction along the segment to the next sample, as in Xournal++'s
/// `PathParameter` and PencilKit's parametric stroke ranges.
enum InkErasing {

    /// One disc of the eraser's region, in world space.
    struct Disc: Sendable, Equatable {
        var center: CGPoint
        var radius: CGFloat
    }

    /// Discs covering the hull swept from `a` to `b` (I-E-2): the radius changes
    /// linearly, and consecutive discs are at most a quarter of the smaller radius apart,
    /// so the covered boundary deviates from the hull by under 0.8% of the radius. The
    /// disc at `a` is not repeated (the previous call ended with it).
    static func discs(from a: Disc, to b: Disc) -> [Disc] {
        let dx = b.center.x - a.center.x, dy = b.center.y - a.center.y
        let length = (dx * dx + dy * dy).squareRoot()
        let spacing = max(min(a.radius, b.radius) / 4, 0.01)
        let steps = max(Int((length / spacing).rounded(.up)), 1)
        return (1...steps).map { step in
            let f = CGFloat(step) / CGFloat(steps)
            return Disc(
                center: CGPoint(x: a.center.x + dx * f, y: a.center.y + dy * f),
                radius: a.radius + (b.radius - a.radius) * f
            )
        }
    }

    /// The whole parameter range of a stroke.
    static func domain(of stroke: InkStroke) -> ClosedRange<Double> {
        0...Double(max(stroke.samples.count - 1, 0))
    }

    /// The parameter ranges of `stroke` the disc touches (I-E-3): where the centerline
    /// is within the disc's radius plus the outline's half width, interpolated linearly
    /// between samples. Sorted and disjoint.
    static func touched(_ stroke: InkStroke, by disc: Disc) -> [ClosedRange<Double>] {
        let samples = stroke.samples
        guard let first = samples.first else { return [] }
        let half = samples.map { Double(InkOutline.halfWidth($0, kind: stroke.kind, width: stroke.width)) }
        let c = disc.center, r = Double(disc.radius)
        if samples.count == 1 {
            let d = hypot(Double(first.location.x - c.x), Double(first.location.y - c.y))
            return d <= r + half[0] ? [0...0] : []
        }
        var ranges: [ClosedRange<Double>] = []
        for i in 0..<(samples.count - 1) {
            let p = samples[i].location, q = samples[i + 1].location
            // Segments whose box, grown by the reach, misses the center cannot be touched.
            let reach = CGFloat(r + max(half[i], half[i + 1]))
            if c.x < min(p.x, q.x) - reach || c.x > max(p.x, q.x) + reach
                || c.y < min(p.y, q.y) - reach || c.y > max(p.y, q.y) + reach { continue }
            let ex = Double(p.x - c.x), ey = Double(p.y - c.y)
            let dx = Double(q.x - p.x), dy = Double(q.y - p.y)
            let r0 = r + half[i], dr = half[i + 1] - half[i]
            // f(u) = |e + u·d|² − (r0 + u·dr)²; touched where f(u) ≤ 0, u in 0…1.
            let qa = dx * dx + dy * dy - dr * dr
            let qb = 2 * (ex * dx + ey * dy - r0 * dr)
            let qc = ex * ex + ey * ey - r0 * r0
            for range in nonPositive(a: qa, b: qb, c: qc) {
                ranges.append((Double(i) + range.lowerBound)...(Double(i) + range.upperBound))
            }
        }
        return union(ranges)
    }

    /// Where `a·u² + b·u + c ≤ 0` for u in 0…1, as closed ranges.
    static func nonPositive(a: Double, b: Double, c: Double) -> [ClosedRange<Double>] {
        func f(_ u: Double) -> Double { (a * u + b) * u + c }
        var cuts: [Double] = []
        let scale = max(abs(a), abs(b), abs(c), 1e-12)
        if abs(a) > scale * 1e-12 {
            let discriminant = b * b - 4 * a * c
            if discriminant >= 0 {
                let root = discriminant.squareRoot()
                // The numerically stable pair of roots.
                let q = -0.5 * (b + (b < 0 ? -root : root))
                if q != 0 { cuts.append(c / q) }
                cuts.append(q / a)
            }
        } else if abs(b) > scale * 1e-12 {
            cuts.append(-c / b)
        }
        let bounds = ([0, 1] + cuts.filter { $0 > 0 && $0 < 1 }).sorted()
        var result: [ClosedRange<Double>] = []
        for (low, high) in zip(bounds, bounds.dropFirst()) where high > low {
            guard f((low + high) / 2) <= 0 else { continue }
            if let last = result.last, last.upperBound >= low {
                result[result.count - 1] = last.lowerBound...high
            } else {
                result.append(low...high)
            }
        }
        return result
    }

    /// Sorted, merged ranges.
    static func union(_ ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var result: [ClosedRange<Double>] = []
        for range in sorted {
            if let last = result.last, range.lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// `ranges` without `removed` (both sorted and disjoint). Ranges of zero length are
    /// dropped, except a one-sample stroke's domain `0...0` when nothing removed it.
    static func subtract(_ removed: [ClosedRange<Double>], from ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        guard !removed.isEmpty else { return ranges }
        var result: [ClosedRange<Double>] = []
        for range in ranges {
            if range.lowerBound == range.upperBound {
                if !removed.contains(where: { $0.contains(range.lowerBound) }) { result.append(range) }
                continue
            }
            var low = range.lowerBound
            for cut in removed where cut.upperBound > low && cut.lowerBound < range.upperBound {
                if cut.lowerBound > low { result.append(low...cut.lowerBound) }
                low = max(low, cut.upperBound)
            }
            if low < range.upperBound { result.append(low...range.upperBound) }
        }
        return result
    }

    /// The sample at parameter `t` (I-E-5): measured values interpolated linearly
    /// between the neighbors; a value absent at either neighbor is absent.
    static func sample(of stroke: InkStroke, at t: Double) -> InkSample {
        let samples = stroke.samples
        let index = min(max(Int(t.rounded(.down)), 0), samples.count - 1)
        let f = t - Double(index)
        guard index + 1 < samples.count, f > 0 else { return samples[index] }
        let a = samples[index], b = samples[index + 1]
        func mix(_ x: Double?, _ y: Double?) -> Double? {
            guard let x, let y else { return nil }
            return x + (y - x) * f
        }
        let cf = CGFloat(f)
        var azimuth: CGVector?
        if let u = a.azimuth, let v = b.azimuth {
            let x = u.dx + (v.dx - u.dx) * cf, y = u.dy + (v.dy - u.dy) * cf
            let length = (x * x + y * y).squareRoot()
            azimuth = length > 0 ? CGVector(dx: x / length, dy: y / length) : u
        }
        return InkSample(
            location: CGPoint(x: a.location.x + (b.location.x - a.location.x) * cf, y: a.location.y + (b.location.y - a.location.y) * cf),
            timeOffset: a.timeOffset + (b.timeOffset - a.timeOffset) * f,
            force: mix(a.force, b.force),
            altitude: mix(a.altitude, b.altitude),
            azimuth: azimuth,
            roll: mix(a.roll, b.roll)
        )
    }

    /// The samples of `stroke` over `range`: the interpolated start, the samples inside,
    /// the interpolated end; time offsets from the first of them.
    static func samples(of stroke: InkStroke, in range: ClosedRange<Double>) -> [InkSample] {
        var result = [sample(of: stroke, at: range.lowerBound)]
        if range.upperBound > range.lowerBound {
            let firstInside = Int(range.lowerBound.rounded(.down)) + 1
            let lastInside = Int(range.upperBound.rounded(.up)) - 1
            if firstInside <= lastInside {
                for index in firstInside...lastInside { result.append(stroke.samples[index]) }
            }
            result.append(sample(of: stroke, at: range.upperBound))
        }
        let start = result[0].timeOffset
        for index in result.indices { result[index].timeOffset -= start }
        return result
    }

    /// The pieces of `stroke` left over `remaining`, each a new stroke (I-E-5).
    static func pieces(of stroke: InkStroke, remaining: [ClosedRange<Double>]) -> [InkStroke] {
        remaining.map { range in
            InkStroke(kind: stroke.kind, color: stroke.color, width: stroke.width, samples: samples(of: stroke, in: range))
        }
    }

    /// The outline of what is erased of `stroke` (its touched ranges), for the dimmed
    /// display (I-E-8).
    static func erasedPath(of stroke: InkStroke, remaining: [ClosedRange<Double>]) -> Path {
        var path = Path()
        for range in subtract(remaining, from: [domain(of: stroke)]) {
            path.addPath(InkOutline.path(samples: samples(of: stroke, in: range), kind: stroke.kind, width: stroke.width))
        }
        return path
    }
}
