import CoreGraphics
import NoteCore
import SwiftUI
import Testing
@testable import NoteInk

/// A frame of pan does no work over all strokes (I-NF-3, NF-PERF-1).
@Suite("Ink per-pass cost")
@MainActor
struct InkPassCostTests {

    /// Strokes that count how often an element is read.
    final class Counter { var reads = 0 }
    struct CountingStrokes: RandomAccessCollection {
        let base: [InkStroke]
        let counter: Counter
        var startIndex: Int { base.startIndex }
        var endIndex: Int { base.endIndex }
        subscript(position: Int) -> InkStroke {
            counter.reads += 1
            return base[position]
        }
    }

    @Test("A pass with the app's unchanged snapshot reads no stroke; a new snapshot reads each once", .timeLimit(.minutes(1)))
    func unchangedSnapshot() {
        let ink = InkLayer()
        let counter = Counter()
        let strokes = CountingStrokes(base: (0..<500).map { InkOutlineTests.line(from: CGPoint(x: 0, y: CGFloat($0) * 30), to: CGPoint(x: 100, y: CGFloat($0) * 30)) }, counter: counter)
        let context = NoteLayerContext(viewport: Viewport(), visibleWorld: CGRect(x: 0, y: 0, width: 800, height: 600), displayScale: 2, isViewportMoving: true)
        let snapshot = InkStrokesSnapshot(strokes)
        _ = ink.drawing(strokes: snapshot, context: context)
        #expect(ink.index.count == 500)
        counter.reads = 0
        for _ in 0..<10 { _ = ink.drawing(strokes: snapshot, context: context) }
        #expect(counter.reads == 0, "frames of a pan read no stroke")
        _ = ink.drawing(strokes: InkStrokesSnapshot(strokes), context: context)
        #expect(counter.reads == 500, "a new snapshot compares each stroke's ID once")
    }
}
