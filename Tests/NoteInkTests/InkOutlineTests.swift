import CoreGraphics
import SwiftUI
import Testing
@testable import NoteInk

@Suite("Ink outlines and index")
@MainActor
struct InkOutlineTests {

    static func line(from a: CGPoint, to b: CGPoint, count: Int = 20, force: Double? = 1, kind: InkKind = .pen, width: Double = 10) -> InkStroke {
        let samples = (0..<count).map { i -> InkSample in
            let t = CGFloat(i) / CGFloat(count - 1)
            return InkSample(location: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), timeOffset: Double(i) / 240, force: force)
        }
        return InkStroke(kind: kind, color: .black, width: width, samples: samples)
    }

    @Test("A tool's nib diameter is the width of the line it draws: a pen's at its force, unforced 0.75; a marker's its width", .timeLimit(.minutes(1)))
    func nibDiameter() {
        let cases: [(InkTool, Double?, Double)] = [
            (.pen(width: 8), nil, 6),
            (.pen(width: 8), 1, 8),
            (.pen(width: 8), 0, 8 * InkOutline.minimumForceWidth),
            (.marker(width: 16), nil, 16),
            (.marker(width: 16), 0.2, 16),
        ]
        for (tool, force, expected) in cases {
            #expect(abs(tool.nibDiameter(force: force) - expected) < 1e-9)
            // The line drawn with it is that wide across.
            let stroke = Self.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), force: force, kind: tool.kind, width: tool.width)
            let height = Double(InkOutline.path(for: stroke).boundingRect.height)
            #expect(abs(height - expected) < 0.01, "\(tool.kind) at \(String(describing: force))")
        }
    }

    @Test("The outline covers the stroke's width along it and its round ends, and nothing beyond (I-R-8)", .timeLimit(.minutes(1)))
    func outline() {
        let stroke = Self.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
        let path = InkOutline.path(for: stroke)
        #expect(path.contains(CGPoint(x: 50, y: 0)))
        #expect(path.contains(CGPoint(x: 50, y: 4.5)) && path.contains(CGPoint(x: 50, y: -4.5)), "full force: half width 5")
        #expect(!path.contains(CGPoint(x: 50, y: 5.5)))
        #expect(path.contains(CGPoint(x: 104.5, y: 0)) && path.contains(CGPoint(x: -4.5, y: 0)), "round ends reach half a width")
        #expect(!path.contains(CGPoint(x: 105.5, y: 0)) && !path.contains(CGPoint(x: -5.5, y: 0)))
        let bounds = InkOutline.bounds(of: stroke)
        #expect(bounds.contains(path.boundingRect))
    }

    @Test("Pen width follows force; a marker keeps its width; no force uses a fixed width; a tap is a dot", .timeLimit(.minutes(1)))
    func widths() {
        let light = InkOutline.path(for: Self.line(from: .zero, to: CGPoint(x: 100, y: 0), force: 0))
        #expect(light.contains(CGPoint(x: 50, y: 1.5)) && !light.contains(CGPoint(x: 50, y: 2)), "zero force: 0.35 × width")
        let unforced = InkOutline.path(for: Self.line(from: .zero, to: CGPoint(x: 100, y: 0), force: nil))
        #expect(unforced.contains(CGPoint(x: 50, y: 3.6)) && !unforced.contains(CGPoint(x: 50, y: 3.9)))
        let marker = InkOutline.path(for: Self.line(from: .zero, to: CGPoint(x: 100, y: 0), force: 0, kind: .marker))
        #expect(marker.contains(CGPoint(x: 50, y: 4.5)))
        let tap = InkStroke(kind: .pen, color: .black, width: 6, samples: [InkSample(location: CGPoint(x: 10, y: 10), force: 1)])
        let dot = InkOutline.path(for: tap)
        #expect(dot.contains(CGPoint(x: 12.5, y: 10)) && !dot.contains(CGPoint(x: 13.5, y: 10)))
    }

    @Test("The index follows the app's strokes by ID and answers region and point queries (I-Q-1, I-D-6)", .timeLimit(.minutes(1)))
    func index() {
        let index = InkIndex()
        let a = Self.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
        let b = Self.line(from: CGPoint(x: 0, y: 1000), to: CGPoint(x: 100, y: 1000))
        let c = Self.line(from: CGPoint(x: 5000, y: 0), to: CGPoint(x: 5100, y: 0))
        var changes = index.sync([a, b])
        #expect(changes.added.map(\.stroke.id) == [a.id, b.id] && changes.removed.isEmpty)
        let generation = index.generation
        changes = index.sync([a, b])
        #expect(changes.added.isEmpty && changes.removed.isEmpty && index.generation == generation, "unchanged input")
        changes = index.sync([b, c])
        #expect(changes.added.map(\.stroke.id) == [c.id] && changes.removed.map(\.stroke.id) == [a.id])
        #expect(index.order == [b.id, c.id])
        #expect(index.ids(intersecting: CGRect(x: -10, y: 990, width: 20, height: 20)) == [b.id])
        #expect(index.ids(near: CGPoint(x: 50, y: 1008), within: 4) == [b.id], "5 pt half width + 4 reaches 1008")
        #expect(index.ids(near: CGPoint(x: 50, y: 1012), within: 4).isEmpty)
        #expect(index.hasStrokes(in: CGRect(x: 5000, y: -5, width: 10, height: 10)))
        #expect(!index.hasStrokes(in: CGRect(x: 2000, y: 2000, width: 10, height: 10)))
        // A stroke larger than the grid limit is still found.
        let huge = Self.line(from: CGPoint(x: -1_000_000, y: 0), to: CGPoint(x: 1_000_000, y: 0))
        index.sync([b, c, huge])
        #expect(index.ids(intersecting: CGRect(x: 300_000, y: -1, width: 2, height: 2)) == [huge.id])
        #expect(index.bounds?.contains(InkOutline.bounds(of: huge)) == true)
    }
}
