#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3s on a real `Note` in a window: a dragged content above the app's views.
    @Suite("Drag layer (integration)")
    @MainActor
    struct NoteDragLayerTests {
        typealias Base = NoteInteractionIntegrationTests
        struct Item: Identifiable { let id: String; var frame: CGRect }

        /// How the layer is placed around the note and the app's bar.
        enum Layers { case none, one, nested, styled }

        @MainActor @Observable
        final class Board {
            var items: [Item]
            var viewport = Viewport()
            var layers: Layers
            var opacity: Double
            /// Text and an edge in the card, so a blurred drawing differs.
            var detailed = false
            /// The scale the app's style shows the drag at (`Layers.styled`).
            var styleScale: CGFloat = 1
            /// Taps the app's bar received.
            var barTaps = 0
            @ObservationIgnored let moves = NoteMoveController<String>()
            init(layers: Layers, opacity: Double = 1, frame: CGRect = CGRect(x: 40, y: 40, width: 120, height: 80)) {
                self.layers = layers
                self.opacity = opacity
                items = [Item(id: "a", frame: frame)]
            }
        }

        /// An app's style: the contents scaled about the press point, without animation.
        struct Scaled: NoteDragLiftStyle {
            let scale: CGFloat

            func makeBody(configuration: Configuration) -> some View {
                configuration.content.scaleEffect(scale, anchor: configuration.anchor)
            }
        }

        /// The app's bar: the bottom third of the window, yellow, over the note.
        static let bar = CGRect(x: 0, y: 200, width: 400, height: 100)

        struct BoardView: View {
            static let blue = Color(red: 0, green: 0, blue: 1)
            static let yellow = Color(red: 1, green: 1, blue: 0)
            @Bindable var board: Board

            var body: some View {
                switch board.layers {
                case .none: Scene(board: board)
                case .one: Scene(board: board).noteDragLayer()
                case .nested: Scene(board: board).noteDragLayer().noteDragLayer()
                // The style's value is read here, not in the scene: the note is not declared
                // again when it changes.
                case .styled: Scene(board: board).noteDragLayer(Scaled(scale: board.styleScale))
                }
            }
        }

        /// The note and the app's bar.
        struct Scene: View {
            @Bindable var board: Board

            var body: some View {
                ZStack(alignment: .topLeading) {
                    Note(viewport: $board.viewport) {
                        NoteContents(board.items, frame: \.frame) { _ in
                            if board.detailed {
                                Text("Ag Note 12")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(BoardView.blue)
                                    .border(Color.black, width: 1)
                            } else {
                                BoardView.blue.opacity(board.opacity).frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .noteMoveController(board.moves)
                    .noteSelectionDecoration(nil)
                    .onNoteEdit { edit in
                        guard case .move(let changes, _, _) = edit else { return }
                        for change in changes {
                            guard let index = board.items.firstIndex(where: { $0.id == change.id }) else { continue }
                            board.items[index].frame = change.after
                        }
                    }
                    BoardView.yellow
                        .frame(width: NoteDragLayerTests.bar.width, height: NoteDragLayerTests.bar.height)
                        .contentShape(Rectangle())
                        .onTapGesture { board.barTaps += 1 }
                        .offset(x: NoteDragLayerTests.bar.minX, y: NoteDragLayerTests.bar.minY)
                }
                .background(.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            Base.settle(window)
            return window
        }

        /// One update and display pass, as a frame.
        static func pass(_ window: NSWindow) {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        /// The colour at a point (top-left origin, points) of the window as drawn now.
        static func color(in window: NSWindow, at point: CGPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                return (1, 1, 1)
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            guard let c = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.deviceRGB) else {
                return (1, 1, 1)
            }
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }

        static func isBlue(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.b > 0.8 && c.r < 0.3 && c.g < 0.3 }
        static func isYellow(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.r > 0.8 && c.g > 0.8 && c.b < 0.5 }
        /// Blue at half opacity over white, drawn once (red and green 0.5); drawn twice they are 0.25.
        static func isHalfBlueOnce(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.b > 0.85 && c.r > 0.38 && c.r < 0.62 }
        static func isWhite(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.r > 0.9 && c.g > 0.9 && c.b > 0.9 }

        @Test("A card moved over the app's bar is drawn above it with a layer, and under it without one (DL-1)", .timeLimit(.minutes(1)))
        func aboveTheBar() throws {
            for layers in [Layers.none, .one] {
                let board = Board(layers: layers)
                let window = Self.makeWindow(board)
                defer { window.close() }
                #expect(board.moves.begin(["a"], at: CGPoint(x: 40, y: 40)))
                board.moves.move(to: CGPoint(x: 40, y: 190))
                Base.settle(window)
                // The card is at y 190...270: its top over the note, its lower part over the bar.
                #expect(Self.isBlue(Self.color(in: window, at: CGPoint(x: 100, y: 195))), "\(layers): above the bar it shows")
                let overBar = Self.color(in: window, at: CGPoint(x: 100, y: 250))
                if layers == .none {
                    #expect(Self.isYellow(overBar), "without a layer the bar covers it: \(overBar)")
                } else {
                    #expect(Self.isBlue(overBar), "with a layer it is above the bar: \(overBar)")
                }
                let bar = Self.color(in: window, at: CGPoint(x: 300, y: 250))
                #expect(Self.isYellow(bar), "the bar is drawn where the card is not: \(bar)")
                #expect(board.moves.end())
                Base.settle(window)
                #expect(board.items[0].frame.origin == CGPoint(x: 40, y: 190), "the drop is one edit as before")
                #expect(Self.isYellow(Self.color(in: window, at: CGPoint(x: 100, y: 250))), "\(layers): at rest it is under the bar")
            }
        }

        @Test("A translucent card is never missing and, once the layer shows it, drawn once: begin, frames, end, cancel, the layer's removal (DL-2)", .timeLimit(.minutes(1)))
        func onceAndNeverMissing() throws {
            let board = Board(layers: .one, opacity: 0.5)
            let window = Self.makeWindow(board)
            defer { window.close() }
            var doubled = 0
            func check(_ point: CGPoint, _ moment: String) {
                let c = Self.color(in: window, at: point)
                #expect(!Self.isWhite(c), "\(moment): missing (\(c))")
                if !Self.isHalfBlueOnce(c) { doubled += 1 }
            }
            #expect(board.moves.begin(["a"], at: CGPoint(x: 40, y: 40)))
            for _ in 0..<3 {
                Self.pass(window)
                check(CGPoint(x: 100, y: 80), "begin")
            }
            for step in 1...10 {
                board.moves.move(to: CGPoint(x: 40 + CGFloat(step) * 8, y: 40))
                Self.pass(window)
                check(CGPoint(x: 100 + CGFloat(step) * 8, y: 80), "frame \(step)")
            }
            Base.settle(window)
            let settled = Self.color(in: window, at: CGPoint(x: 180, y: 80))
            #expect(Self.isHalfBlueOnce(settled), "drawn once while it moves: \(settled)")
            #expect(board.moves.end())
            for _ in 0..<3 {
                Self.pass(window)
                check(CGPoint(x: 180, y: 80), "end")
            }
            Base.settle(window)
            #expect(Self.isHalfBlueOnce(Self.color(in: window, at: CGPoint(x: 180, y: 80))), "drawn once at rest")

            #expect(board.moves.begin(["a"], at: CGPoint(x: 120, y: 40)))
            board.moves.move(to: CGPoint(x: 120, y: 100))
            Base.settle(window)
            #expect(Self.isHalfBlueOnce(Self.color(in: window, at: CGPoint(x: 180, y: 140))), "drawn once in a second move")
            #expect(board.moves.cancel())
            for _ in 0..<3 {
                Self.pass(window)
                check(CGPoint(x: 180, y: 80), "cancel")
            }

            // Taking the layer away changes the view's type, so SwiftUI makes the note again and
            // its move ends (Stage 3f D-2): the card is at rest, drawn once.
            #expect(board.moves.begin(["a"], at: CGPoint(x: 120, y: 40)))
            board.moves.move(to: CGPoint(x: 120, y: 100))
            Base.settle(window)
            board.layers = .none
            for _ in 0..<3 {
                Self.pass(window)
                check(CGPoint(x: 180, y: 80), "layer removed")
            }
            Base.settle(window)
            #expect(Self.isHalfBlueOnce(Self.color(in: window, at: CGPoint(x: 180, y: 80))), "the Canvas draws it at rest, once")
            print("NoteDragLayerTests: passes drawn twice: \(doubled)")
        }

        #if DEBUG
        @Test("A move frame moves the layer without evaluating or drawing its canvas again; a pan with no move does not touch it (DL-4)", .timeLimit(.minutes(1)))
        func cost() throws {
            let board = Board(layers: .one)
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.moves.begin(["a"], at: CGPoint(x: 40, y: 40)))
            Base.settle(window)
            let bodies = DragLayerTesting.canvasBodies.load(ordering: .relaxed)
            let renders = DragLayerTesting.canvasRenders.load(ordering: .relaxed)
            #expect(bodies >= 1 && renders >= 1, "the layer drew the move")
            for step in 1...30 {
                board.moves.move(to: CGPoint(x: 40 + CGFloat(step) * 3, y: 40 + CGFloat(step) * 5))
                Self.pass(window)
            }
            Base.settle(window)
            #expect(Self.isBlue(Self.color(in: window, at: CGPoint(x: 200, y: 250))), "it moved with the frames")
            #expect(DragLayerTesting.canvasBodies.load(ordering: .relaxed) == bodies, "no evaluation per frame")
            #expect(DragLayerTesting.canvasRenders.load(ordering: .relaxed) == renders, "no drawing per frame")
            #expect(board.moves.cancel())
            Base.settle(window)
            // A style that only scales the drawing builds and draws it once per move (DL-7).
            board.layers = .styled
            Base.settle(window)
            #expect(board.moves.begin(["a"], at: CGPoint(x: 40, y: 40)))
            Base.settle(window)
            let styledBodies = DragLayerTesting.canvasBodies.load(ordering: .relaxed)
            let styledRenders = DragLayerTesting.canvasRenders.load(ordering: .relaxed)
            for step in 1...10 {
                board.styleScale = step.isMultiple(of: 2) ? 1 : 0.4
                Self.pass(window)
                board.moves.move(to: CGPoint(x: 40 + CGFloat(step) * 4, y: 40 + CGFloat(step) * 6))
                Self.pass(window)
            }
            Base.settle(window)
            #expect(DragLayerTesting.canvasBodies.load(ordering: .relaxed) == styledBodies, "no evaluation for the style")
            #expect(DragLayerTesting.canvasRenders.load(ordering: .relaxed) == styledRenders, "no drawing for the style")
            #expect(board.moves.cancel())
            Base.settle(window)
            let idle = (DragLayerTesting.canvasBodies.load(ordering: .relaxed), DragLayerTesting.canvasRenders.load(ordering: .relaxed))
            board.viewport.offset.x -= 30
            Base.settle(window)
            #expect(DragLayerTesting.canvasBodies.load(ordering: .relaxed) == idle.0 && DragLayerTesting.canvasRenders.load(ordering: .relaxed) == idle.1)
        }
        #endif

        @Test("The app's style shows the move: scaled about the press point, which stays under the pointer, and back (DL-7)", .timeLimit(.minutes(1)))
        func style() throws {
            let zoomed = Viewport(offset: CGPoint(x: 10, y: 10), zoom: 2)
            for (viewport, press, to, inside, outside) in [
                // Pressed at the card's centre: it shrinks around the pointer.
                (Viewport(), CGPoint(x: 100, y: 80), CGPoint(x: 100, y: 250), [CGPoint(x: 100, y: 250), CGPoint(x: 112, y: 257)],
                 [CGPoint(x: 150, y: 250), CGPoint(x: 100, y: 215), CGPoint(x: 100, y: 285)]),
                // Pressed near its top left corner: the corner side stays at the pointer.
                (Viewport(), CGPoint(x: 60, y: 60), CGPoint(x: 60, y: 230), [CGPoint(x: 60, y: 230), CGPoint(x: 80, y: 240)],
                 [CGPoint(x: 100, y: 235), CGPoint(x: 150, y: 280), CGPoint(x: 45, y: 215)]),
                // At zoom 2 off the origin: the card's centre at (210, 250) on screen, 240×160.
                (zoomed, CGPoint(x: 100, y: 80), CGPoint(x: 100, y: 120), [CGPoint(x: 210, y: 250), CGPoint(x: 232, y: 264)],
                 [CGPoint(x: 300, y: 250), CGPoint(x: 210, y: 215), CGPoint(x: 210, y: 290)]),
            ] {
                let board = Board(layers: .styled)
                board.viewport = viewport
                let window = Self.makeWindow(board)
                defer { window.close() }
                #expect(board.moves.begin(["a"], at: press))
                board.moves.move(to: to)
                Base.settle(window)
                for point in inside + outside {
                    #expect(Self.isBlue(Self.color(in: window, at: point)), "at scale 1 the card covers \(point)")
                }
                board.styleScale = 0.25
                Base.settle(window)
                for point in inside {
                    #expect(Self.isBlue(Self.color(in: window, at: point)), "the small card is at \(point)")
                }
                for point in outside {
                    #expect(Self.isYellow(Self.color(in: window, at: point)), "the bar shows at \(point)")
                }
                board.styleScale = 1
                Base.settle(window)
                for point in inside + outside {
                    #expect(Self.isBlue(Self.color(in: window, at: point)), "back at its size at \(point)")
                }
                #expect(board.moves.cancel())
            }
        }

        @Test("Nested layers draw a note's move once (DL-6)", .timeLimit(.minutes(1)))
        func nested() throws {
            let board = Board(layers: .nested, opacity: 0.5)
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.moves.begin(["a"], at: CGPoint(x: 40, y: 40)))
            board.moves.move(to: CGPoint(x: 40, y: 60))
            Base.settle(window)
            let c = Self.color(in: window, at: CGPoint(x: 100, y: 100))
            #expect(Self.isHalfBlueOnce(c), "once: \(c)")
            #expect(board.moves.cancel())
        }

        @Test("A press on the app's bar under a lifted card reaches the bar (DL-5)", .timeLimit(.minutes(1)))
        func pressGoesThrough() throws {
            let board = Board(layers: .one)
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.moves.begin(["a"], at: CGPoint(x: 40, y: 40)))
            board.moves.move(to: CGPoint(x: 40, y: 190))
            Base.settle(window)
            #expect(Self.isBlue(Self.color(in: window, at: CGPoint(x: 100, y: 250))))
            Base.mouse(.leftMouseDown, CGPoint(x: 100, y: 250), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 100, y: 250), in: window)
            Base.settle(window)
            #expect(board.barTaps == 1)
            #expect(board.moves.cancel())
        }

        @Test("The person's drag with the pointer goes above the bar too", .timeLimit(.minutes(1)))
        func pointerDrag() throws {
            let board = Board(layers: .one)
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.mouse(.leftMouseDown, CGPoint(x: 100, y: 80), in: window)
            for step in 1...10 {
                Base.mouse(.leftMouseDragged, CGPoint(x: 100, y: 80 + CGFloat(step) * 15), in: window)
            }
            Base.settle(window)
            // The card is at y 190...270.
            let overBar = Self.color(in: window, at: CGPoint(x: 100, y: 250))
            #expect(Self.isBlue(overBar), "above the bar while the pointer drags it: \(overBar)")
            Base.mouse(.leftMouseUp, CGPoint(x: 100, y: 230), in: window)
            Base.settle(window)
            #expect(board.items[0].frame.origin == CGPoint(x: 40, y: 190))
        }

        @Test("At the move's start a lifted card shows the pixels it showed at rest, at zoom 0.5, 1 and 2 and off the pixel grid (DL-3)", .timeLimit(.minutes(1)))
        func samePixels() throws {
            for (zoom, offset) in [(CGFloat(0.5), CGPoint(x: 10, y: 10)), (1, .zero), (2, CGPoint(x: -20, y: -20)), (1, CGPoint(x: 10.25, y: 10.75))] {
                // A card with an edge and text, its lower part under the bar at rest, at every zoom.
                let viewport = Viewport(offset: offset, zoom: zoom)
                let board = Board(layers: .one, frame: viewport.screenToWorld(CGRect(x: 40, y: 150, width: 150, height: 90)))
                board.detailed = true
                board.viewport = viewport
                let window = Self.makeWindow(board)
                defer { window.close() }
                let card = board.viewport.worldToScreen(board.items[0].frame)
                let top = CGRect(x: card.minX + 2, y: card.minY + 2, width: card.width - 4, height: min(card.height, Self.bar.minY - card.minY) - 4)
                let rest = Self.pixels(of: window, in: top)
                #expect(Self.isYellow(Self.color(in: window, at: CGPoint(x: card.minX + 8, y: Self.bar.minY + 20))), "zoom \(zoom): under the bar at rest")
                #expect(board.moves.begin(["a"], at: board.items[0].frame.origin))
                Base.settle(window)
                let lifted = Self.pixels(of: window, in: top)
                #expect(!rest.isEmpty && rest == lifted, "zoom \(zoom), offset \(offset): \(Self.difference(rest, lifted)) of \(rest.count) pixels differ")
                #expect(Self.isBlue(Self.color(in: window, at: CGPoint(x: card.minX + 8, y: Self.bar.minY + 20))), "zoom \(zoom): the layer draws it")
                #expect(board.moves.cancel())
            }
        }

        /// The device pixels of `rect` (points, top-left origin) as drawn now.
        static func pixels(of window: NSWindow, in rect: CGRect) -> [UInt32] {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            var result: [UInt32] = []
            for y in Int((rect.minY * scale).rounded(.up))..<Int((rect.maxY * scale).rounded(.down)) {
                for x in Int((rect.minX * scale).rounded(.up))..<Int((rect.maxX * scale).rounded(.down)) {
                    var pixel = [Int](repeating: 0, count: 4)
                    rep.getPixel(&pixel, atX: x, y: y)
                    result.append(UInt32(pixel[0]) << 24 | UInt32(pixel[1]) << 16 | UInt32(pixel[2]) << 8 | UInt32(pixel[3]))
                }
            }
            return result
        }

        static func difference(_ a: [UInt32], _ b: [UInt32]) -> Int {
            zip(a, b).filter { $0 != $1 }.count + abs(a.count - b.count)
        }
    }
}
#endif
