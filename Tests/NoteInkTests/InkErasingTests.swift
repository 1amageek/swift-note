import CoreGraphics
import Foundation
import Testing
@testable import NoteInk

/// The geometry of erasing (Ink SPEC 4.1).
@Suite("Ink erasing geometry")
struct InkErasingTests {

    typealias Disc = InkErasing.Disc

    /// A straight pen stroke from (0, 0) to (100, 0), a sample every 10.
    static func line(force: Double? = nil, width: Double = 4) -> InkStroke {
        InkStroke(kind: .pen, color: .black, width: width, samples: (0...10).map { i in
            InkSample(location: CGPoint(x: Double(i) * 10, y: 0), timeOffset: Double(i) * 0.01, force: force)
        })
    }

    @Test("A disc through the middle cuts the stroke where the outline meets it, into two new pieces (I-E-3, I-E-5)")
    func cutThroughMiddle() {
        let stroke = Self.line()
        // No force: half width = 4 · 0.75 / 2 = 1.5; touched where |x − 50| ≤ 10 + 1.5.
        let touched = InkErasing.touched(stroke, by: Disc(center: CGPoint(x: 50, y: 0), radius: 10))
        #expect(touched.count == 1)
        #expect(abs(touched[0].lowerBound - 3.85) < 1e-9 && abs(touched[0].upperBound - 6.15) < 1e-9)
        let left = InkErasing.subtract(touched, from: [InkErasing.domain(of: stroke)])
        let pieces = InkErasing.pieces(of: stroke, remaining: left)
        guard pieces.count == 2 else {
            Issue.record("expected two pieces, got \(pieces.count)")
            return
        }
        #expect(pieces.map { $0.samples.map(\.location.x) }.map { $0.map { ($0 * 100).rounded() / 100 } }
                == [[0, 10, 20, 30, 38.5], [61.5, 70, 80, 90, 100]])
        #expect(pieces.allSatisfy { $0.id != stroke.id && $0.kind == stroke.kind && $0.color == stroke.color && $0.width == stroke.width })
        #expect(pieces[0].id != pieces[1].id)
        #expect(pieces[1].samples.first?.timeOffset == 0, "time offsets start at the piece")
        #expect(abs((pieces[1].samples.last?.timeOffset ?? 0) - (0.1 - 0.0615)) < 1e-9)
    }

    @Test("The width counts where it is drawn: a light part is missed where a pressed part is touched (I-E-3)")
    func variableWidth() {
        // Force 0 at the start, 1 at the end: half widths 0.35·5 … 5 for width 10.
        var stroke = Self.line(width: 10)
        for i in stroke.samples.indices { stroke.samples[i].force = Double(i) / 10 }
        // A disc 6 above the line: it meets the outline only where the half width exceeds 4.
        let touched = InkErasing.touched(stroke, by: Disc(center: CGPoint(x: 50, y: 6), radius: 2))
        #expect(touched.isEmpty, "at x = 50 the half width is 0.675·5 = 3.375")
        let near = InkErasing.touched(stroke, by: Disc(center: CGPoint(x: 95, y: 6), radius: 2))
        #expect(!near.isEmpty, "at x = 95 the half width is about 4.8")
    }

    @Test("A dot is erased whole or kept whole; a stroke covered whole leaves no pieces")
    func dotsAndWholeStrokes() {
        let dot = InkStroke(kind: .pen, color: .black, width: 4, samples: [InkSample(location: CGPoint(x: 5, y: 5))])
        #expect(InkErasing.touched(dot, by: Disc(center: CGPoint(x: 5, y: 15), radius: 5)).isEmpty)
        let hit = InkErasing.touched(dot, by: Disc(center: CGPoint(x: 5, y: 10), radius: 5))
        #expect(hit == [0...0])
        #expect(InkErasing.subtract(hit, from: [0...0]).isEmpty)
        #expect(InkErasing.subtract([], from: [0...0]) == [0...0])
        let stroke = Self.line()
        let all = InkErasing.touched(stroke, by: Disc(center: CGPoint(x: 50, y: 0), radius: 60))
        #expect(InkErasing.pieces(of: stroke, remaining: InkErasing.subtract(all, from: [InkErasing.domain(of: stroke)])).isEmpty)
    }

    @Test("Cut samples interpolate measured values; a value absent at a neighbor stays absent (I-E-5, I-D-2)")
    func interpolation() {
        let stroke = InkStroke(kind: .pen, color: .black, width: 2, samples: [
            InkSample(location: CGPoint(x: 0, y: 0), timeOffset: 0, force: 0.2, altitude: 1.0, azimuth: CGVector(dx: 1, dy: 0), roll: nil),
            InkSample(location: CGPoint(x: 10, y: 0), timeOffset: 1, force: 0.6, altitude: 0.5, azimuth: CGVector(dx: 0, dy: 1), roll: 0.3),
        ])
        let mid = InkErasing.sample(of: stroke, at: 0.25)
        #expect(mid.location == CGPoint(x: 2.5, y: 0))
        #expect(abs(mid.timeOffset - 0.25) < 1e-12 && abs((mid.force ?? 0) - 0.3) < 1e-12 && abs((mid.altitude ?? 0) - 0.875) < 1e-12)
        #expect(mid.roll == nil, "roll is absent at the first sample")
        let azimuth = mid.azimuth ?? .zero
        #expect(abs((azimuth.dx * azimuth.dx + azimuth.dy * azimuth.dy) - 1) < 1e-9, "renormalized")
        #expect(InkErasing.sample(of: stroke, at: 1) == stroke.samples[1])
    }

    @Test("The hull between two eraser samples is covered by discs a quarter radius apart (I-E-2)")
    func discSpacing() {
        let discs = InkErasing.discs(from: Disc(center: .zero, radius: 8), to: Disc(center: CGPoint(x: 100, y: 0), radius: 4))
        #expect(discs.last == Disc(center: CGPoint(x: 100, y: 0), radius: 4))
        var previous = Disc(center: .zero, radius: 8)
        for disc in discs {
            #expect(hypot(disc.center.x - previous.center.x, disc.center.y - previous.center.y) <= 1.0 + 1e-9)
            previous = disc
        }
    }

    @Test("Bitmap size follows the tilt; fixed width and stroke erasers do not (I-E-7)")
    func sizeFactor() {
        let bitmap = InkEraser.bitmap()
        #expect(bitmap.sizeFactor(altitude: .pi / 2) == 1)
        #expect(bitmap.sizeFactor(altitude: .pi / 4) == 1)
        #expect(abs(bitmap.sizeFactor(altitude: .pi / 8) - 2) < 1e-12)
        #expect(bitmap.sizeFactor(altitude: 0) == 3)
        #expect(bitmap.sizeFactor(altitude: nil) == 1)
        #expect(InkEraser.fixedWidthBitmap().sizeFactor(altitude: 0) == 1)
        #expect(InkEraser.vector().sizeFactor(altitude: 0) == 1)
        #expect(InkEraser(.vector, width: 0).width == 1)
    }

    /// A deterministic generator for the property test.
    struct Generator {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    @Test("Random strokes and drags: the pieces lie outside every disc, and everything outside lies on a piece (I-E-6)")
    func exactRemoval() {
        var random = Generator(state: 42)
        for _ in 0..<200 {
            let count = 2 + Int(random.next() * 12)
            var point = CGPoint(x: random.next() * 100, y: random.next() * 100)
            var samples: [InkSample] = []
            // One input per stroke: every sample has force, or none has.
            let hasForce = random.next() < 0.8
            for i in 0..<count {
                samples.append(InkSample(location: point, timeOffset: Double(i) * 0.01, force: hasForce ? random.next() : nil))
                point.x += (random.next() - 0.5) * 30
                point.y += (random.next() - 0.5) * 30
            }
            // Repeated points and absent force mixed in.
            if random.next() < 0.3 { samples.insert(samples[count / 2], at: count / 2) }
            let stroke = InkStroke(kind: random.next() < 0.5 ? .pen : .marker, color: .black, width: 1 + random.next() * 12, samples: samples)
            let discs = (0..<(1 + Int(random.next() * 4))).map { _ in
                Disc(center: CGPoint(x: random.next() * 100, y: random.next() * 100), radius: 2 + random.next() * 15)
            }
            var left = [InkErasing.domain(of: stroke)]
            for disc in discs { left = InkErasing.subtract(InkErasing.touched(stroke, by: disc), from: left) }

            func reach(_ t: Double, _ disc: Disc) -> Double {
                let s = InkErasing.sample(of: stroke, at: t)
                let half = Double(InkOutline.halfWidth(s, kind: stroke.kind, width: stroke.width))
                return hypot(Double(s.location.x - disc.center.x), Double(s.location.y - disc.center.y)) - (Double(disc.radius) + half)
            }
            let domain = InkErasing.domain(of: stroke)
            for step in 0...400 {
                let t = domain.upperBound * Double(step) / 400
                let outside = discs.allSatisfy { reach(t, $0) > 1e-6 }
                let kept = left.contains { $0.contains(t) }
                if outside { #expect(kept, "untouched t = \(t) must lie on a piece") }
                if kept, !left.contains(where: { $0.lowerBound == t || $0.upperBound == t }) {
                    #expect(discs.allSatisfy { reach(t, $0) >= -1e-6 }, "kept t = \(t) must be outside every disc")
                }
            }
            for piece in InkErasing.pieces(of: stroke, remaining: left) {
                #expect(piece.samples.count >= 2)
                #expect(piece.samples.allSatisfy { $0.location.x.isFinite && $0.location.y.isFinite })
            }
        }
    }
}
