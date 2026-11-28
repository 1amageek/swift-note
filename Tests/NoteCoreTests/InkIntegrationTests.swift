#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteInk
@testable import NoteCore

extension WindowHostedTests {
    /// Ink on a real `Note`. The macOS host gives the layer the viewport, hit test and
    /// claims; input is driven through the layer's entry points, which the iOS recognizer
    /// calls with Pencil touches (screen points of the surface).
    @Suite("Ink (integration)")
    @MainActor
    struct InkIntegrationTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "card", frame: CGRect(x: 300, y: 40, width: 120, height: 80)),
                Item(id: "widget", frame: CGRect(x: 300, y: 200, width: 120, height: 80)),
            ]
            var strokes: [InkStroke] = []
            var edits: [InkEdit] = []
            var noteEdits: [NoteEdit<String>] = []
            var selection: Set<String> = []
            var viewport = Viewport()
            /// False: the app ignores ink edits (a rejected stroke).
            var stores = true

            func apply(_ edit: InkEdit) {
                edits.append(edit)
                guard stores else { return }
                switch edit {
                case .add(let stroke): strokes.append(stroke)
                case .erase(let removed):
                    let ids = Set(removed.map(\.id))
                    strokes.removeAll { ids.contains($0.id) }
                case .split(let splits):
                    let pieces = Dictionary(uniqueKeysWithValues: splits.map { ($0.original.id, $0.pieces) })
                    strokes = strokes.flatMap { pieces[$0.id] ?? [$0] }
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            let ink: InkLayer
            var body: some View {
                Note(selection: $board.selection, viewport: $board.viewport) {
                    NoteContents(board.items, frame: \.frame) { _ in
                        Color(red: 0, green: 0, blue: 1)
                    }
                    .takesPencil { $0.id == "widget" }
                }
                .onNoteEdit { board.noteEdits.append($0) }
                .noteInk(ink, strokes: board.strokes) { board.apply($0) }
                .background(Color.white)
            }
        }

        static let size = CGSize(width: 480, height: 320)

        static func makeWindow(_ board: Board, ink: InkLayer) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board, ink: ink))
            window.orderFrontRegardless()
            return window
        }

        static func settle(_ timeout: Duration, in window: NSWindow, until done: () -> Bool = { false }) async {
            let deadline = ContinuousClock.now + timeout
            while !done(), ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }

        static func sample(_ x: CGFloat, _ y: CGFloat, index: Int? = nil) -> InkCapturedSample {
            InkCapturedSample(sample: InkSample(location: CGPoint(x: x, y: y), force: 1), updateIndex: index)
        }

        /// Draws a horizontal stroke in screen points.
        static func draw(_ ink: InkLayer, from x0: CGFloat, to x1: CGFloat, y: CGFloat) {
            _ = ink.began(sample(x0, y))
            let steps = 12
            for step in 1...steps {
                let x = x0 + (x1 - x0) * CGFloat(step) / CGFloat(steps)
                ink.moved([sample(x, y)], predicted: [sample(x + 4, y)])
            }
            ink.ended()
        }

        static func darkness(in window: NSWindow, at point: CGPoint) -> CGFloat {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            guard let c = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.deviceRGB) else { return 0 }
            return 1 - (c.redComponent + c.greenComponent + c.blueComponent) / 3
        }

        @Test("A stroke claims input, commits one add in world space, is drawn by the pass, and leaves the live layer (I-IN-2, I-D-4, I-R-4)", .timeLimit(.minutes(1)))
        func drawStroke() async {
            let board = Board()
            board.viewport = Viewport(offset: CGPoint(x: 20, y: 10), zoom: 2)
            let ink = InkLayer()
            ink.input = .draw(.pen(InkColor(red: 0, green: 0, blue: 0), width: 6))
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)
            #expect(ink.host != nil, "installed on the macOS host")

            _ = ink.began(Self.sample(40, 60))
            #expect(ink.host?.isClaimed == true, "a stroke claims the surface's input")
            for x in stride(from: 50, through: 200, by: 10) { ink.moved([Self.sample(CGFloat(x), 60)], predicted: [Self.sample(CGFloat(x) + 8, 60)]) }
            #expect(ink.liveStrokes.count == 1 && ink.liveStrokes[0].samples.count == 18, "17 measured + 1 predicted shown live")
            ink.ended()
            #expect(ink.host?.isClaimed == false)
            #expect(board.edits.count == 1)
            guard case .add(let stroke) = board.edits.first else {
                Issue.record("expected an add")
                return
            }
            #expect(stroke.samples.count == 17, "the prediction is not stored")
            #expect(stroke.samples.first?.location == CGPoint(x: 10, y: 25), "screen (40, 60) at zoom 2, offset (20, 10)")
            #expect(stroke.width == 3, "6 screen points at zoom 2")
            #expect(!ink.liveStrokes.isEmpty, "the live layer still shows it until a pass draws it")

            await Self.settle(.seconds(2), in: window) { ink.liveStrokes.isEmpty && ink.tiles.renderingCount == 0 }
            #expect(ink.liveStrokes.isEmpty, "a pass drew the stored stroke: the live layer let go")
            #expect(Self.darkness(in: window, at: CGPoint(x: 120, y: 60)) > 0.6, "the pass draws the stroke")
            #expect(Self.darkness(in: window, at: CGPoint(x: 120, y: 80)) < 0.1)
            #expect(board.noteEdits.isEmpty)

            // Pan: the ink moves with the viewport (AC-I-4).
            board.viewport = Viewport(offset: CGPoint(x: 20, y: 60), zoom: 2)
            await Self.settle(.seconds(1), in: window) { Self.darkness(in: window, at: CGPoint(x: 120, y: 110)) > 0.6 }
            #expect(Self.darkness(in: window, at: CGPoint(x: 120, y: 110)) > 0.6)
            #expect(Self.darkness(in: window, at: CGPoint(x: 120, y: 60)) < 0.1)
        }

        @Test("An eraser drag removes the strokes it touches in one edit (I-IN-9)", .timeLimit(.minutes(1)))
        func erase() async {
            let board = Board()
            let ink = InkLayer()
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)
            Self.draw(ink, from: 20, to: 200, y: 50)
            Self.draw(ink, from: 20, to: 200, y: 100)
            Self.draw(ink, from: 20, to: 200, y: 250)
            await Self.settle(.milliseconds(300), in: window)
            #expect(board.strokes.count == 3)
            ink.input = .erase(.vector(width: 16))
            // Samples far apart: the strokes lie between them, not near any of them.
            _ = ink.began(Self.sample(100, 30))
            ink.moved([Self.sample(100, 75), Self.sample(100, 125)], predicted: [])
            #expect(ink.dimmedPaths.count == 2, "marked strokes are shown dimmed during the drag")
            ink.ended()
            #expect(board.edits.count == 4)
            guard case .erase(let removed) = board.edits.last else {
                Issue.record("expected one erase edit")
                return
            }
            #expect(removed.map(\.id) == Array(board.edits.prefix(2)).compactMap { if case .add(let s) = $0 { s.id } else { nil } })
            #expect(board.strokes.count == 1)
            // A cancelled drag removes nothing.
            _ = ink.began(Self.sample(100, 250))
            ink.cancelled()
            #expect(board.edits.count == 4)
            await Self.settle(.seconds(1), in: window) { Self.darkness(in: window, at: CGPoint(x: 150, y: 50)) < 0.1 }
            #expect(Self.darkness(in: window, at: CGPoint(x: 150, y: 50)) < 0.1, "the erased stroke is gone from the pass")
            #expect(Self.darkness(in: window, at: CGPoint(x: 150, y: 250)) > 0.5)
        }

        @Test("A pixel eraser cuts the strokes it passes over into pieces in one edit, in place; strokes the app removed meanwhile are left out (I-E-5, I-E-8)", .timeLimit(.minutes(1)))
        func pixelEraser() async {
            let board = Board()
            let ink = InkLayer()
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)
            Self.draw(ink, from: 20, to: 200, y: 50)
            Self.draw(ink, from: 20, to: 200, y: 100)
            Self.draw(ink, from: 20, to: 200, y: 250)
            await Self.settle(.milliseconds(300), in: window)
            let drawn = board.strokes
            #expect(drawn.count == 3)
            ink.input = .erase(.fixedWidthBitmap(width: 20))
            // A vertical drag through the first two strokes at x = 100.
            _ = ink.began(Self.sample(100, 30))
            ink.moved([Self.sample(100, 75), Self.sample(100, 125)], predicted: [])
            #expect(ink.dimmedPaths.count == 2, "the erased parts are shown dimmed during the drag")
            #expect(ink.dimmedPaths.allSatisfy { $0.boundingRect.width < 40 }, "only the parts it passed over")
            ink.ended()
            #expect(ink.dimmedPaths.isEmpty)
            guard case .split(let splits) = board.edits.last, board.edits.count == 4 else {
                Issue.record("expected one split edit, got \(board.edits)")
                return
            }
            #expect(splits.map(\.original.id) == [drawn[0].id, drawn[1].id], "in the app's order")
            #expect(splits.allSatisfy { $0.pieces.count == 2 })
            #expect(board.strokes.count == 5)
            #expect(board.strokes.last?.id == drawn[2].id, "the pieces replace their stroke in place")
            for split in splits {
                // Width 3 at force 1: the half width is 1.5; the eraser's radius is 10.
                let ends = split.pieces.map { ($0.samples.first!.location.x, $0.samples.last!.location.x) }
                #expect(abs(ends[0].1 - 88.5) < 0.01 && abs(ends[1].0 - 111.5) < 0.01, "cut where the outline meets the eraser: \(ends)")
                #expect(Set(split.pieces.map(\.id)).isDisjoint(with: [split.original.id]))
            }
            await Self.settle(.seconds(1), in: window) {
                ink.tiles.renderingCount == 0 && Self.darkness(in: window, at: CGPoint(x: 100, y: 50)) < 0.1
            }
            #expect(Self.darkness(in: window, at: CGPoint(x: 100, y: 50)) < 0.1, "the erased part is gone from the pass")
            #expect(Self.darkness(in: window, at: CGPoint(x: 60, y: 50)) > 0.5, "the pieces are drawn")
            #expect(Self.darkness(in: window, at: CGPoint(x: 150, y: 100)) > 0.5)

            // The app removes a touched stroke during the drag: the edit leaves it out.
            let third = board.strokes[4]
            _ = ink.began(Self.sample(150, 230))
            ink.moved([Self.sample(150, 270)], predicted: [])
            #expect(ink.dimmedPaths.count == 1)
            board.strokes.removeAll { $0.id == third.id }
            await Self.settle(.milliseconds(300), in: window)
            #expect(ink.dimmedPaths.isEmpty, "a removed stroke is no longer shown dimmed")
            let before = board.edits.count
            ink.ended()
            #expect(board.edits.count == before, "nothing left to erase: no edit")

            // A cancelled drag erases nothing.
            _ = ink.began(Self.sample(60, 30))
            ink.moved([Self.sample(60, 70)], predicted: [])
            ink.cancelled()
            #expect(board.edits.count == before)
            #expect(ink.dimmedPaths.isEmpty)
        }

        @Test("A Pencil without pressure: its zero-force stroke is stored without force, and the layer learns it (I-D-7)", .timeLimit(.minutes(1)))
        func zeroForcePencil() async {
            let board = Board()
            let ink = InkLayer()
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)
            #expect(ink.measuresForce == nil)
            func stroke(force: Double, y: CGFloat) {
                func at(_ x: CGFloat) -> InkCapturedSample { InkCapturedSample(sample: InkSample(location: CGPoint(x: x, y: y), force: force), updateIndex: nil) }
                _ = ink.began(at(20))
                ink.moved([at(80), at(140)], predicted: [])
                ink.ended()
            }
            stroke(force: 0, y: 60)
            guard case .add(let flat) = board.edits.last else {
                Issue.record("expected an add")
                return
            }
            #expect(flat.samples.allSatisfy { $0.force == nil })
            #expect(ink.measuresForce == false)
            // The next stroke is drawn live without force, as it will be committed.
            _ = ink.began(InkCapturedSample(sample: InkSample(location: CGPoint(x: 20, y: 200), force: 0.08), updateIndex: nil))
            #expect(ink.liveStrokes.last?.samples.allSatisfy { $0.force == nil } == true)
            ink.cancelled()
            stroke(force: 0.6, y: 120)
            guard case .add(let pressed) = board.edits.last else {
                Issue.record("expected an add")
                return
            }
            #expect(pressed.samples.allSatisfy { $0.force == 0.6 })
            #expect(ink.measuresForce == true)
        }

        @Test("A content that takes Pencil gets the touch; a claimed stroke goes to the app; a rejected stroke leaves (I-IN-7, I-IN-8)", .timeLimit(.minutes(1)))
        func routing() async {
            let board = Board()
            let ink = InkLayer()
            var claimedPhases: [InkClaimedStroke] = []
            ink.claimsStroke = { point, hit in hit?.id == AnyHashable("card") }
            ink.onClaimedStroke = { claimedPhases.append($0) }
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)

            #expect(!ink.began(Self.sample(350, 240)), "the widget takes Pencil")
            #expect(ink.host?.isClaimed == false)

            #expect(ink.began(Self.sample(350, 80)))
            ink.moved([Self.sample(360, 80)], predicted: [])
            ink.ended()
            #expect(claimedPhases.count == 3 && claimedPhases.last == .ended)
            #expect(board.edits.isEmpty && ink.liveStrokes.isEmpty, "a claimed stroke is not ink")

            board.stores = false
            ink.estimatedUpdateTimeout = .milliseconds(100)
            Self.draw(ink, from: 20, to: 200, y: 150)
            #expect(board.edits.count == 1 && !ink.liveStrokes.isEmpty)
            await Self.settle(.seconds(1), in: window) { ink.liveStrokes.isEmpty }
            #expect(ink.liveStrokes.isEmpty, "the app did not store it: it leaves the live layer")
            #expect(Self.darkness(in: window, at: CGPoint(x: 120, y: 150)) < 0.1)
        }

        @Test("A stroke waits for estimated values; the timeout commits it (I-IN-4)", .timeLimit(.minutes(1)))
        func estimated() async {
            let board = Board()
            let ink = InkLayer()
            ink.estimatedUpdateTimeout = .milliseconds(150)
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)
            _ = ink.began(Self.sample(20, 50, index: 1))
            ink.moved([Self.sample(60, 50, index: 2)], predicted: [])
            ink.updated(1, with: InkCapturedSample(sample: InkSample(location: CGPoint(x: 20, y: 52), force: 0.3), updateIndex: 1), final: true)
            ink.ended()
            #expect(board.edits.isEmpty, "sample 2 still expects an update")
            await Self.settle(.milliseconds(600), in: window) { !board.edits.isEmpty }
            guard case .add(let stroke) = board.edits.first else {
                Issue.record("the timeout commits")
                return
            }
            #expect(stroke.samples[0].location == CGPoint(x: 20, y: 52) && stroke.samples[0].force == 0.3)
            #expect(board.edits.count == 1)
        }

        @Test("An image of a world region renders the strokes off the main actor (I-R-9)", .timeLimit(.minutes(1)))
        func export() async throws {
            let board = Board()
            let ink = InkLayer()
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window)
            Self.draw(ink, from: 20, to: 200, y: 50)
            await Self.settle(.milliseconds(300), in: window)
            let image = try await ink.image(of: CGRect(x: 0, y: 0, width: 240, height: 100), scale: 2)
            #expect(image.width == 480 && image.height == 200)
            #expect(InkTileTests.alpha(image, x: 200, y: 100) > 200)
            #expect(InkTileTests.alpha(image, x: 200, y: 180) == 0)
            await #expect(throws: InkRasterError.invalidSize) {
                try await ink.image(of: CGRect(x: 0, y: 0, width: 0, height: 10), scale: 2)
            }
        }
    }
}

enum InkTileTests {
    static func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel[3]
    }
}
#endif
