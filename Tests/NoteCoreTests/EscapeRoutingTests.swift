#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Escape while a content is edited: a handler inside the content comes first; only an
    /// Escape nothing inside handles ends editing.
    @Suite("Escape routing (integration)")
    @MainActor
    struct EscapeRoutingTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        @MainActor
        @Observable
        final class Board {
            var items = [Item(id: "panel", frame: CGRect(x: 40, y: 40, width: 200, height: 120))]
            var editing: String?
            /// The content handles Escape itself (it closes something of its own).
            var handlesEscape = true
            var escapesHandled = 0
        }

        /// An edited content with its own focusable control that handles Escape.
        struct Panel: View {
            let board: Board
            @Environment(\.isNoteEditing) private var isEditing
            @FocusState private var focused: Bool
            var body: some View {
                Color.orange
                    .focusable()
                    .focused($focused)
                    .onKeyPress(.escape) {
                        guard board.handlesEscape else { return .ignored }
                        board.escapesHandled += 1
                        return .handled
                    }
                    .onChange(of: isEditing, initial: true) { _, editing in focused = editing }
            }
        }

        /// A native view that takes keyboard focus when the content is edited and passes
        /// keys it does not use up the responder chain (as `MKMapView` does).
        struct NativeFocus: NSViewRepresentable {
            final class KeyView: NSView {
                override var acceptsFirstResponder: Bool { true }
                override func viewDidMoveToWindow() {
                    super.viewDidMoveToWindow()
                    Task { @MainActor [weak self] in
                        guard let self, let window = self.window else { return }
                        window.makeFirstResponder(self)
                    }
                }
            }
            func makeNSView(context: Context) -> KeyView { KeyView() }
            func updateNSView(_ nsView: KeyView, context: Context) {}
        }

        struct BoardView: View {
            @Bindable var board: Board
            var native = false
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        if native {
                            NativeView(board: board)
                        } else {
                            Panel(board: board)
                        }
                    }
                    .editable { _ in true }
                }
            }
        }

        struct NativeView: View {
            let board: Board
            @Environment(\.isNoteEditing) private var isEditing
            var body: some View {
                if isEditing { NativeFocus() } else { Color.orange }
            }
        }

        static func settle(_ timeout: Duration, in window: NSWindow, until done: () -> Bool) async {
            let deadline = ContinuousClock.now + timeout
            while !done(), ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }

        func run(handlesEscape: Bool, native: Bool = false) async -> Board {
            let board = Board()
            board.handlesEscape = handlesEscape
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            SurfaceHostingTesting.acceptsFirstMouse = true
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board, native: native))
            window.orderFrontRegardless()
            defer { window.close() }
            await Self.settle(.milliseconds(300), in: window) { false }
            NoteConnectorIntegrationTests.doubleClick(CGPoint(x: 140, y: 100), in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == "panel" }
            await Self.settle(.milliseconds(300), in: window) { false }
            if native {
                #expect(window.firstResponder is NativeFocus.KeyView, "the native view holds keyboard focus")
            }
            LiveNodeIntegrationTests.escape(in: window)
            await Self.settle(.milliseconds(500), in: window) { false }
            return board
        }

        @Test("A content's own Escape handler comes first and editing goes on", .timeLimit(.minutes(1)))
        func contentHandlesEscape() async {
            let board = await run(handlesEscape: true)
            #expect(board.escapesHandled == 1)
            #expect(board.editing == "panel")
        }

        @Test("Escape passed up by a native view holding keyboard focus ends editing", .timeLimit(.minutes(1)))
        func nativeViewEscapeEndsEditing() async {
            let board = await run(handlesEscape: false, native: true)
            #expect(board.editing == nil)
        }

        @Test("An Escape the content does not handle ends editing", .timeLimit(.minutes(1)))
        func unhandledEscapeEndsEditing() async {
            let board = await run(handlesEscape: false)
            #expect(board.escapesHandled == 0)
            #expect(board.editing == nil)
        }
    }
}
#endif
