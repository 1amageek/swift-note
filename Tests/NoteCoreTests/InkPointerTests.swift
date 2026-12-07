#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteInk
@testable import NoteCore

extension WindowHostedTests {
    /// Mouse drawing on the Mac (O-INK-8) with real window events through the AppKit
    /// recognizer, the claim and the live layer.
    @Suite("Ink pointer drawing (integration)")
    @MainActor
    struct InkPointerTests {
        typealias Board = InkIntegrationTests.Board

        static func makeWindow(_ board: Board, ink: InkLayer) -> NSWindow {
            InkIntegrationTests.makeWindow(board, ink: ink)
        }

        nonisolated(unsafe) static var pressNumber = 9_000

        /// One press as AppKit numbers it: the drags and the release carry the press's
        /// event number (gesture recognizers follow a press by it).
        static func drag(from start: CGPoint, to end: CGPoint, in window: NSWindow, during: () -> Void = {}) {
            pressNumber += 1
            let number = pressNumber
            func send(_ type: NSEvent.EventType, _ point: CGPoint) {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.x, y: InkIntegrationTests.size.height - point.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
                ) else { preconditionFailure("Could not create a mouse event") }
                NSApplication.shared.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            send(.leftMouseDown, start)
            for step in 1...10 {
                let t = CGFloat(step) / 10
                send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            }
            during()
            send(.leftMouseUp, end)
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        @Test("With pointer drawing off, a drag moves a card and draws nothing", .timeLimit(.minutes(1)))
        func off() async {
            let board = Board()
            let ink = InkLayer()
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            Self.drag(from: CGPoint(x: 340, y: 80), to: CGPoint(x: 380, y: 100), in: window)
            #expect(board.edits.isEmpty)
            #expect(board.noteEdits.count == 1, "the card moved")
        }

        @Test("With pointer drawing on, a drag draws a stroke: claimed, shown live, one add, then drawn by the pass", .timeLimit(.minutes(1)))
        func draws() async {
            let board = Board()
            board.viewport = Viewport(offset: CGPoint(x: 10, y: 0), zoom: 1)
            let ink = InkLayer()
            ink.allowsPointerDrawing = true
            ink.input = .draw(.pen(InkColor(red: 0, green: 0, blue: 0), width: 6))
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            var shownDuringDrag = false
            var claimedDuringDrag = false
            Self.drag(from: CGPoint(x: 40, y: 150), to: CGPoint(x: 240, y: 150), in: window) {
                shownDuringDrag = ink.platform?.live.shownIDs.isEmpty == false
                claimedDuringDrag = ink.host?.isClaimed == true
            }
            #expect(shownDuringDrag, "the live layer draws the stroke while the mouse is down")
            #expect(claimedDuringDrag)
            #expect(ink.host?.isClaimed == false)
            #expect(board.noteEdits.isEmpty && board.selection.isEmpty, "the surface never saw the drag")
            guard case .add(let stroke) = board.edits.first, board.edits.count == 1 else {
                Issue.record("expected one add, got \(board.edits)")
                return
            }
            #expect(stroke.samples.first?.location == CGPoint(x: 30, y: 150), "screen (40, 150) with the viewport offset (10, 0)")
            #expect(stroke.samples.allSatisfy { $0.force == nil }, "a mouse has no force")
            await InkIntegrationTests.settle(.seconds(2), in: window) { ink.platform?.live.shownIDs.isEmpty == true && ink.tiles.renderingCount == 0 }
            #expect(ink.platform?.live.shownIDs.isEmpty == true)
            #expect(InkIntegrationTests.darkness(in: window, at: CGPoint(x: 140, y: 150)) > 0.5)
        }

        @Test("With pointer drawing on, a drag that starts on a selected content's resize handle draws and does not resize (Stage 3i UI-3, N-INPUT-2)", .timeLimit(.minutes(1)))
        func drawsOverHandle() async {
            let board = Board()
            board.selection = ["card"]
            let ink = InkLayer()
            ink.allowsPointerDrawing = true
            ink.input = .draw(.pen(InkColor(red: 0, green: 0, blue: 0), width: 6))
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            // The card's bottom-trailing corner, where the standard resize handle is.
            Self.drag(from: CGPoint(x: 420, y: 120), to: CGPoint(x: 460, y: 160), in: window)
            #expect(!board.noteEdits.contains { if case .resize = $0 { true } else { false } }, "\(board.noteEdits)")
            guard case .add = board.edits.first, board.edits.count == 1 else {
                Issue.record("expected one add, got \(board.edits)")
                return
            }
        }

        @Test("The capture view and the overlay sit beside the surface's NSHostingView, not inside it (N-INPUT-1)", .timeLimit(.minutes(1)))
        func outsideHostingView() async throws {
            let board = Board()
            let ink = InkLayer()
            ink.allowsPointerDrawing = true
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            let host = try #require(ink.host)
            let capture = try #require(ink.platform?.capture)
            #expect(!Self.isHostingView(host.view), "the host view is the surface's container")
            for view in [capture, host.overlayView] {
                let parent = try #require(view.superview)
                #expect(parent === host.view && !Self.isHostingView(parent), "\(type(of: view)) is in \(type(of: parent))")
            }
            let hosting = host.view.subviews.filter(Self.isHostingView)
            #expect(hosting.count == 1 && host.view.subviews.first === hosting.first, "the surface is below the overlay and the extension views")
        }

        /// Whether the view is an NSHostingView (SwiftUI owns its subviews).
        static func isHostingView(_ view: NSView) -> Bool {
            sequence(first: type(of: view) as AnyClass, next: { class_getSuperclass($0) })
                .contains { NSStringFromClass($0).contains("NSHostingView") }
        }

        @Test("While pointer drawing is on, scrolling still pans the surface", .timeLimit(.minutes(1)))
        func scrollPans() async {
            let board = Board()
            let ink = InkLayer()
            ink.allowsPointerDrawing = true
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            guard let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -40, wheel2: 0, wheel3: 0) else {
                Issue.record("Could not create a scroll-wheel event")
                return
            }
            // CGEvent locations have a top-left origin on the main screen.
            let frame = window.frame
            let screenHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
            cgEvent.location = CGPoint(x: frame.midX, y: screenHeight - frame.midY)
            guard let event = NSEvent(cgEvent: cgEvent) else {
                Issue.record("Could not convert the scroll-wheel event")
                return
            }
            window.sendEvent(event)
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
            #expect(ink.host?.viewport.offset.y == -40, "the capture view passes the scroll to the surface host")
        }

        @Test("A press on a content that takes Pencil goes to the content; the eraser drags remove strokes", .timeLimit(.minutes(1)))
        func routingAndErasing() async {
            let board = Board()
            let ink = InkLayer()
            ink.allowsPointerDrawing = true
            let window = Self.makeWindow(board, ink: ink)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            Self.drag(from: CGPoint(x: 320, y: 220), to: CGPoint(x: 340, y: 230), in: window)
            #expect(board.edits.isEmpty, "the widget takes the press")
            #expect(board.noteEdits.count == 1, "and the surface moved it")

            Self.drag(from: CGPoint(x: 20, y: 100), to: CGPoint(x: 220, y: 100), in: window)
            #expect(board.strokes.count == 1)
            ink.input = .erase(.vector(width: 20))
            Self.drag(from: CGPoint(x: 120, y: 60), to: CGPoint(x: 120, y: 140), in: window)
            #expect(board.strokes.isEmpty)
            guard case .erase(let removed) = board.edits.last else {
                Issue.record("expected an erase")
                return
            }
            #expect(removed.count == 1)

            // The pixel erasers cut what the mouse passes over (Ink SPEC 4.1).
            ink.input = .draw(.pen())
            Self.drag(from: CGPoint(x: 20, y: 100), to: CGPoint(x: 220, y: 100), in: window)
            #expect(board.strokes.count == 1)
            for eraser in [InkEraser.bitmap(width: 20), .fixedWidthBitmap(width: 20)] {
                ink.input = .erase(eraser)
                let before = board.strokes.count
                Self.drag(from: CGPoint(x: 60 + CGFloat(before) * 60, y: 60), to: CGPoint(x: 60 + CGFloat(before) * 60, y: 140), in: window)
                guard case .split(let splits) = board.edits.last else {
                    Issue.record("expected a split for \(eraser.kind), got \(String(describing: board.edits.last))")
                    return
                }
                #expect(splits.count == 1 && splits[0].pieces.count == 2, "\(eraser.kind) cuts the stroke in two")
                #expect(board.strokes.count == before + 1)
            }
        }
    }
}
#endif
