#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3c on a real `Note`: commands through the controller, user scrolling against
    /// the pan switch, events.
    @Suite("Note viewport (integration)")
    @MainActor
    struct NoteViewportIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable { let id: String; var frame: CGRect }

        @MainActor
        @Observable
        final class Board {
            var items = [Item(id: "far", frame: CGRect(x: 1000, y: 800, width: 100, height: 100))]
            var viewport = Viewport()
            var configuration = NoteConfiguration()
            var events: [NoteInteractionEvent<String>] = []
            let controller = NoteViewportController<String>()
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(viewport: $board.viewport) {
                    NoteContents(board.items, frame: \.frame) { _ in Color(red: 1, green: 0, blue: 0) }
                }
                .noteConfiguration(board.configuration)
                .noteViewportController(board.controller)
                .onNoteInteraction { board.events.append($0) }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        static func scroll(_ dx: Int32, in window: NSWindow) {
            guard let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else {
                preconditionFailure("Could not create a scroll-wheel event")
            }
            let frame = window.frame
            let screenHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
            cgEvent.location = CGPoint(x: frame.midX, y: screenHeight - frame.midY)
            guard let event = NSEvent(cgEvent: cgEvent) else { preconditionFailure("Could not convert the scroll event") }
            window.sendEvent(event)
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
        }

        static func isRed(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.r > 0.8 && c.g < 0.5 && c.b < 0.5 }

        @Test("Fit brings a far content into view; an animated center moves there; the binding and events follow (V-1..V-5)", .timeLimit(.minutes(1)))
        func commands() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(!Self.isRed(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 200, y: 150))))
            #expect(board.controller.fit(padding: 50))
            // The motion ends on the main actor after the idle interval: wait with `await`
            // (a nested run loop would starve main-actor tasks).
            await InkIntegrationTests.settle(.seconds(1), in: window) { board.viewport == board.controller.viewport }
            #expect(Self.isRed(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 200, y: 150))), "the content fills the middle")
            #expect(board.viewport == board.controller.viewport, "written back when the motion ended")

            board.events = []
            #expect(board.controller.center(on: "far", zoom: 0.5, animation: .easeInOut(duration: 0.15)))
            await InkIntegrationTests.settle(.seconds(2), in: window) { !board.controller.isMoving && board.viewport.zoom == 0.5 }
            #expect(board.viewport == Viewport(offset: CGPoint(x: 200 - 1050 * 0.5, y: 150 - 850 * 0.5), zoom: 0.5))
            #expect(board.events == [.began(.viewport), .ended(.viewport, committed: true)])
        }

        @Test("With panning off, scrolling does not move the viewport; with it on, it does (V-6)", .timeLimit(.minutes(1)))
        func panSwitch() {
            let board = Board()
            board.configuration.allowsPan = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.scroll(-40, in: window)
            #expect(board.controller.viewport == Viewport())
            board.configuration.allowsPan = true
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
            Self.scroll(-40, in: window)
            #expect(board.controller.viewport.offset.x == -40)
        }
    }
}
#endif
