#if os(macOS)
import AppKit
import Observation
import Synchronization
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3f D-2 on a real `Note`: switching documents with `noteDocument`.
    @Suite("Note documents (integration)")
    @MainActor
    struct NoteDocumentIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable { let id: String; var frame: CGRect; var declaresPort = false }
        struct Link: Identifiable, Hashable { let id: String; var connection: NoteConnection<String> }
        struct Document {
            var items: [Item]
            var links: [Link] = []
            var viewport = Viewport()
        }

        @MainActor
        @Observable
        final class Board {
            var documents: [String: Document] = [
                // In "A", content a declares a port "p" at its top-leading corner.
                "A": Document(items: [
                    Item(id: "a", frame: CGRect(x: 40, y: 100, width: 100, height: 60), declaresPort: true),
                    Item(id: "b", frame: CGRect(x: 260, y: 100, width: 100, height: 60)),
                ]),
                // In "B", a has the same ID and declares nothing; its connector names "p".
                "B": Document(items: [
                    Item(id: "a", frame: CGRect(x: 40, y: 100, width: 100, height: 60)),
                    Item(id: "b", frame: CGRect(x: 260, y: 100, width: 100, height: 60)),
                ], links: [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a", port: "p"), target: NoteEndpoint("b")))]),
            ]
            var document = "A"
            var selection: Set<String> = []
            var edits: [NoteEdit<String>] = []
            var events: [NoteInteractionEvent<String>] = []
            var viewportWrites: [String: [Viewport]] = [:]
            let controller = NoteViewportController<String>()

            var current: Document { documents[document] ?? Document(items: []) }
            var viewport: Binding<Viewport> {
                let document = document
                return Binding(
                    get: { self.documents[document]?.viewport ?? Viewport() },
                    set: { self.documents[document]?.viewport = $0; self.viewportWrites[document, default: []].append($0) }
                )
            }
        }

        final class Recorder: Sendable {
            let connectors = Mutex<[String: Path]>([:])
        }

        struct ItemView: View {
            let item: Item
            @Environment(\.noteContentPorts) private var declarePorts
            var body: some View {
                Color(white: 0.85)
                    .onAppear {
                        guard item.declaresPort else { return }
                        declarePorts?([NotePort("p", position: .zero, direction: .top)], size: item.frame.size)
                    }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            let recorder: Recorder
            var body: some View {
                Note(selection: $board.selection, viewport: board.viewport) {
                    NoteContents(board.current.items, frame: \.frame) { ItemView(item: $0) }
                    NoteConnectors(board.current.links, connection: \.connection)
                }
                .noteDocument(board.document)
                .noteViewportController(board.controller)
                .onNoteEdit { board.edits.append($0) }
                .onNoteInteraction { board.events.append($0) }
                .noteSelectionDecoration { [recorder] context, selection in
                    recorder.connectors.withLock { recorded in
                        for connector in selection.connectors { recorded[connector.id] = connector.path }
                    }
                    NoteSelectionDecoration.drawStandard(in: &context, selection)
                }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board, recorder: Recorder = Recorder()) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board, recorder: recorder))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        @Test("Switching documents mid-drag cancels the drag without an edit (D-2)", .timeLimit(.minutes(1)))
        func cancelsInteraction() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.mouse(.leftMouseDown, CGPoint(x: 90, y: 130), in: window)
            for step in 1...4 { Base.mouse(.leftMouseDragged, CGPoint(x: 90 + 10 * CGFloat(step), y: 130), in: window) }
            Base.settle(window)
            #expect(board.events.last == .began(.drag(["a"])))
            board.document = "B"
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            #expect(board.events.last == .ended(.drag(["a"]), committed: false))
            Base.mouse(.leftMouseDragged, CGPoint(x: 160, y: 130), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 160, y: 130), in: window)
            Base.settle(window)
            #expect(board.edits.isEmpty)
            #expect(board.current.items[0].frame.origin == CGPoint(x: 40, y: 100))
        }

        @Test("A content of the new document with an old ID does not inherit the old view's ports (D-2)", .timeLimit(.minutes(1)))
        func freshContentState() async {
            let board = Board()
            let recorder = Recorder()
            let window = Self.makeWindow(board, recorder: recorder)
            defer { window.close() }
            await InkIntegrationTests.settle(.milliseconds(100), in: window)
            board.document = "B"
            board.selection = ["ab"]
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { recorder.connectors.withLock { $0["ab"] != nil } }
            guard let path = recorder.connectors.withLock({ $0["ab"] }) else {
                Issue.record("the connector was not drawn")
                return
            }
            // Without the port, the end attaches where the line toward b leaves a: its
            // trailing side (x 140), not a's top-leading corner (40, 100).
            var start: CGPoint?
            path.forEach { element in
                if start == nil, case .move(let point) = element { start = point }
            }
            #expect(start.map { abs($0.x - 140) < 0.5 && abs($0.y - 130) < 0.5 } == true, "\(String(describing: start))")
        }

        @Test("Switching during a viewport animation stops it and writes nothing into either document (D-2)", .timeLimit(.minutes(1)))
        func viewportSwitch() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.documents["B"]?.viewport = Viewport(offset: CGPoint(x: 7, y: 7), zoom: 1)
            #expect(board.controller.set(Viewport(offset: CGPoint(x: -300, y: 0), zoom: 2), animation: .linear(duration: 0.4)))
            await InkIntegrationTests.settle(.milliseconds(60), in: window)
            board.document = "B"
            await InkIntegrationTests.settle(.milliseconds(700), in: window)
            #expect(board.viewportWrites.isEmpty, "\(board.viewportWrites)")
            #expect(board.controller.viewport == Viewport(offset: CGPoint(x: 7, y: 7), zoom: 1), "the new document's viewport")
            let viewportEvents = board.events.filter { event in
                event == .began(.viewport) || event == .ended(.viewport, committed: true) || event == .ended(.viewport, committed: false)
            }
            #expect(viewportEvents == [NoteInteractionEvent<String>.began(.viewport), .ended(.viewport, committed: false)])
        }
    }
}
#endif
