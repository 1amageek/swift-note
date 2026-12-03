#if os(iOS) || os(macOS)
import CoreGraphics
import QuartzCore
import SwiftUI
import Testing
#if os(iOS)
import UIKit
#else
import AppKit
#endif
@testable import NoteInk
@testable import NoteCore

/// Strokes that wait for estimated values beside the next ones (I-IN-11), through the
/// layer's entry points, which the recognizer calls.
@Suite("Ink layer")
@MainActor
struct InkLayerTests {

    /// A layer on a surface, the edits it emitted, and the surface's overlay.
    @MainActor
    final class Surface {
        let ink = InkLayer()
        let host: NoteInputHost
        var edits: [InkEdit] = []

        static func host() -> NoteInputHost {
            #if os(iOS)
            let view = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
            let overlay = UIView(frame: view.bounds)
            #else
            let view = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
            let overlay = NSView(frame: view.bounds)
            #endif
            view.addSubview(overlay)
            return NoteInputHost(view: view, overlayView: overlay, viewport: { Viewport() }, hitTest: { _ in nil }, claimChanged: { _ in })
        }

        init() {
            host = Self.host()
            ink.estimatedUpdateTimeout = .seconds(60)
            ink.editHandler = { [weak self] in self?.edits.append($0) }
            ink.install(in: host)
        }

        /// What the end of a main-thread turn does to the overlay's layers.
        func commitTurn() {
            #if os(iOS)
            host.overlayView.layer.layoutIfNeeded()
            #else
            host.overlayView.layer?.layoutIfNeeded()
            #endif
        }

        /// The y of each added stroke's first sample, in the order of the edits.
        var added: [CGFloat] {
            edits.compactMap { if case .add(let stroke) = $0 { stroke.samples.first?.location.y } else { nil } }
        }
    }

    static func sample(_ x: CGFloat, _ y: CGFloat, index: Int? = nil, force: Double = 0.5) -> InkCapturedSample {
        InkCapturedSample(sample: InkSample(location: CGPoint(x: x, y: y), force: force), updateIndex: index)
    }

    enum Event: Hashable { case begin(Int), end(Int), settle(Int), timeOut(Int) }

    @Test("In every order of ends, settles and timeouts of three strokes, the next stroke begins at once, none goes missing, and the edits come in drawing order (I-IN-11)", .timeLimit(.minutes(1)))
    func everyOrder() {
        // Every sequence of what can happen next, replayed from the start.
        func next(after path: [Event]) -> [Event] {
            var events: [Event] = []
            for stroke in 0..<3 {
                let began = path.contains(.begin(stroke)), ended = path.contains(.end(stroke))
                let resolved = path.contains(.settle(stroke)) || path.contains(.timeOut(stroke))
                if !began, stroke == 0 || path.contains(.end(stroke - 1)) { events.append(.begin(stroke)) }
                if began, !ended { events.append(.end(stroke)) }
                if began, !resolved { events.append(.settle(stroke)) }
                if ended, !resolved { events.append(.timeOut(stroke)) }
            }
            return events
        }
        var sequences = 0
        func check(_ path: [Event]) {
            let events = next(after: path)
            if events.isEmpty { sequences += 1; replay(path) }
            for event in events { check(path + [event]) }
        }
        func replay(_ path: [Event]) {
            let surface = Surface()
            let ink = surface.ink
            var ids: [Int: UUID] = [:]
            for (position, event) in path.enumerated() {
                switch event {
                case .begin(let k):
                    #expect(ink.began(Self.sample(0, CGFloat(k), index: k)), "\(path)")
                    ids[k] = ink.capture?.id
                case .end(let k):
                    ink.moved([Self.sample(10, CGFloat(k))], predicted: [])
                    ink.ended()
                case .settle(let k): ink.updated(k, with: Self.sample(0, CGFloat(k), index: k, force: 0.9), final: true)
                case .timeOut(let k): if let id = ids[k] { ink.timeOut(id) }
                }
                let done = path[...position]
                let expected = (0..<3).prefix { k in
                    done.contains(.end(k)) && (done.contains(.settle(k)) || done.contains(.timeOut(k)))
                }
                #expect(surface.added == expected.map { CGFloat($0) }, "\(Array(done))")
                #expect(Set(ink.liveStrokes.map(\.id)) == Set(ids.values), "every stroke is shown: \(Array(done))")
            }
        }
        check([])
        #expect(sequences > 100)
    }

    @Test("A settled value reaches the stroke that expects it while another is drawn (I-IN-11)")
    func updateReachesItsStroke() {
        let surface = Surface(), ink = surface.ink
        _ = ink.began(Self.sample(0, 1, index: 7))
        ink.ended()
        _ = ink.began(Self.sample(0, 2, index: 8))
        ink.updated(7, with: Self.sample(3, 1, index: 7, force: 0.9), final: true)
        guard case .add(let first) = surface.edits.first else { Issue.record("the first stroke commits"); return }
        #expect(first.samples.map(\.location.x) == [3] && first.samples[0].force == 0.9)
        #expect(ink.capture?.samples.map(\.location) == [CGPoint(x: 0, y: 2)], "the stroke being drawn is untouched")
    }

    @Test("An eraser drag and leaving the surface commit the waiting strokes; each edit goes to the handler its stroke began with (I-IN-11)")
    func eraserAndDetachCommit() {
        let surface = Surface(), ink = surface.ink
        _ = ink.began(Self.sample(0, 1, index: 1))
        ink.ended()
        ink.input = .erase(.vector(width: 10))
        _ = ink.began(Self.sample(200, 200))
        #expect(surface.added == [1])
        ink.ended()

        ink.input = .draw(.pen())
        _ = ink.began(Self.sample(0, 2, index: 2))
        ink.ended()
        // The app shows another document: its handler must not get this stroke.
        var other: [InkEdit] = []
        ink.editHandler = { other.append($0) }
        ink.uninstall(from: surface.host)
        #expect(surface.added == [1, 2] && other.isEmpty)
        #expect(ink.settling.isEmpty && ink.capture == nil)
    }

    @Test("A new surface that takes the layer before the old one lets go keeps it: the live layer, the input and the strokes are the new one's (N-INPUT-1)")
    func surfaceReplaced() throws {
        let surface = Surface(), ink = surface.ink
        let old = try #require(ink.platform?.live)
        // A stroke waits and another is drawn on the old surface.
        _ = ink.began(Self.sample(0, 1, index: 1))
        ink.ended()
        _ = ink.began(Self.sample(0, 2))
        let next = Surface.host()
        ink.install(in: next)
        #expect(surface.added == [1], "the waiting stroke is kept, the one being drawn is cancelled")
        #expect(!surface.host.isClaimed && ink.capture == nil)
        ink.uninstall(from: surface.host)

        #expect(ink.host === next)
        let live = try #require(ink.platform?.live, "the old surface going away leaves the new one's")
        #expect(live !== old && ink.liveRenderer === live)
        _ = ink.began(Self.sample(0, 100))
        ink.moved([Self.sample(50, 100)], predicted: [])
        #expect(live.shownIDs.contains(try #require(ink.capture?.id)), "the stroke is drawn while it is drawn")
        ink.ended()
        #if os(iOS)
        ink.allowsFingerDrawing = true
        #expect(next.view.gestureRecognizers?.compactMap { $0 as? InkPencilGestureRecognizer }.first?.allowedTouchTypes.count == 2)
        #expect(surface.host.view.gestureRecognizers?.contains { $0 is InkPencilGestureRecognizer } != true, "the old surface takes no more touches")
        #endif
        ink.uninstall(from: next)
        #expect(ink.platform == nil && ink.host == nil && ink.liveRenderer == nil)
    }

    @Test("A move is drawn at once; the estimated updates of one turn are drawn once, with the newest values; an unchanged stroke is not rebuilt (I-R-4)")
    func updatesDrawOnce() async throws {
        let surface = Surface(), ink = surface.ink
        let live = try #require(ink.platform?.live)
        _ = ink.began(Self.sample(0, 10, index: 0))
        let id = try #require(ink.capture?.id)
        var count = live.renderCount
        ink.moved((1...4).map { Self.sample(CGFloat($0) * 10, 10, index: $0) }, predicted: [Self.sample(60, 10)])
        #expect(live.renderCount == count + 1 && (live.path(of: id)?.boundingBox.maxX ?? 0) > 60, "the tip and the prediction, at once")

        func update(_ y: CGFloat) {
            for index in 0...4 { ink.updated(index, with: Self.sample(CGFloat(index) * 10, y, index: index), final: false) }
        }
        count = live.renderCount
        update(40)
        #expect(live.renderCount == count)
        surface.commitTurn()
        #expect(live.renderCount == count + 1 && (live.path(of: id)?.boundingBox.maxY ?? 0) > 40, "five updates drawn once")
        surface.commitTurn()
        #expect(live.renderCount == count + 1, "a turn without input draws nothing")

        // Updates before a move: the move draws them.
        update(50)
        ink.moved([Self.sample(80, 10)], predicted: [])
        surface.commitTurn()
        #expect(live.renderCount == count + 2 && (live.path(of: id)?.boundingBox.maxY ?? 0) > 50)

        // Without a layout they are drawn in the next turn.
        update(90)
        for _ in 0..<100 where live.renderCount == count + 2 { await Task.yield() }
        #expect(live.renderCount == count + 3 && (live.path(of: id)?.boundingBox.maxY ?? 0) > 90)

        // The ended stroke stays while the next one is drawn, without being rebuilt.
        ink.ended()
        _ = ink.began(Self.sample(0, 100))
        let outlines = live.outlineCount
        ink.moved([Self.sample(20, 100)], predicted: [])
        #expect(live.shownIDs.count == 2 && live.outlineCount == outlines + 1)
    }
}
#endif
