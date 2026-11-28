#if os(macOS)
import AppKit
import Observation
import Synchronization
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3e on a real `Note` with window events: start areas, the app's draft, the
    /// rejected callback, the drawn geometry and moving dashes.
    @Suite("Note connections (integration)")
    @MainActor
    struct NoteConnectionIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable { let id: String; var frame: CGRect }
        struct Link: Identifiable, Hashable { let id: String; var connection: NoteConnection<String> }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "a", frame: CGRect(x: 40, y: 100, width: 100, height: 60)),
                Item(id: "b", frame: CGRect(x: 260, y: 100, width: 100, height: 60)),
                Item(id: "c", frame: CGRect(x: 260, y: 220, width: 100, height: 60)),
            ]
            var links: [Link] = []
            var selection: Set<String> = []
            var start: NoteConnectionArea = .ports
            var style = NoteConnectorStyle()
            var edits: [NoteEdit<String>] = []
            var rejected: [NoteConnection<String>] = []
            let controller = NoteConnectionController<String>()

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].frame = change.after }
                }
            }
        }

        final class Recorder: Sendable {
            let connectors = Mutex<[String: Path]>([:])
        }

        struct BoardView: View {
            @Bindable var board: Board
            let recorder: Recorder
            var body: some View {
                Note(selection: $board.selection) {
                    NoteContents(board.items, frame: \.frame) { _ in Color(white: 0.85) }
                        // c is only a target: it starts nothing.
                        .connectable(start: board.start) { $0.id != "c" }
                    NoteConnectors(board.links, connection: \.connection) { [style = board.style] _ in style }
                }
                .noteConnectionRule { $0.source.content != $0.target.content && $0.target.content != "c" }
                .noteConnectionController(board.controller)
                .onNoteConnectionRejected { board.rejected.append($0) }
                .onNoteEdit { board.apply($0) }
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

        static func connects(_ board: Board) -> [NoteConnection<String>] {
            board.edits.compactMap { if case .connect(let connection) = $0 { connection } else { nil } }
        }

        @Test("A border start area connects from an unselected content; a content start area connects instead of moving (CN-2)", .timeLimit(.minutes(1)))
        func startAreas() {
            let board = Board()
            board.start = .border
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Just above a's top border (y 100), onto b's middle.
            Base.drag(from: CGPoint(x: 90, y: 96), to: CGPoint(x: 310, y: 130), in: window)
            #expect(Self.connects(board) == [NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"))])
            // The middle of a still moves it.
            Base.drag(from: CGPoint(x: 90, y: 130), to: CGPoint(x: 100, y: 130), in: window)
            #expect(board.items[0].frame.origin == CGPoint(x: 50, y: 100))

            board.edits = []
            board.start = .content
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
            Base.drag(from: CGPoint(x: 100, y: 130), to: CGPoint(x: 310, y: 130), in: window)
            #expect(Self.connects(board) == [NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"))])
            #expect(board.items[0].frame.origin == CGPoint(x: 50, y: 100), "the content did not move")
            #expect(board.edits.count == 1)
        }

        @Test("The app's draft finds its target, survives the user's clicks, and connects or is rejected (CN-3, CN-4)", .timeLimit(.minutes(1)))
        func appDraft() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            let controller = board.controller
            #expect(controller.draft == nil)
            #expect(!controller.begin(from: NoteEndpoint("missing"), at: .zero))
            #expect(!controller.begin(from: NoteEndpoint("c"), at: .zero), "not connectable")
            #expect(controller.draft == nil)
            #expect(controller.begin(from: NoteEndpoint("a"), at: CGPoint(x: 90, y: 130)))
            #expect(controller.move(to: CGPoint(x: 310, y: 130)))
            #expect(controller.draft == NoteConnectionDraft(
                source: NoteEndpoint("a"), location: CGPoint(x: 310, y: 130), target: NoteEndpoint("b"),
                isAccepted: true, isDrivenByApp: true
            ))
            // The user's click on empty space neither ends nor moves it.
            Base.mouse(.leftMouseDown, CGPoint(x: 200, y: 40), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 200, y: 40), in: window)
            Base.settle(window)
            #expect(controller.draft?.target == NoteEndpoint("b"))
            #expect(controller.end())
            #expect(Self.connects(board) == [NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"))])
            #expect(controller.draft == nil)

            // The rule refuses c: reported, not written.
            #expect(controller.begin(from: NoteEndpoint("a"), at: CGPoint(x: 90, y: 130)))
            #expect(controller.move(to: CGPoint(x: 310, y: 250)))
            #expect(controller.draft?.isAccepted == false)
            #expect(controller.end())
            #expect(board.rejected == [NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("c"))])
            #expect(board.edits.count == 1)
        }

        @Test("A user drag over a refused target reports a rejection and writes nothing (CN-4)", .timeLimit(.minutes(1)))
        func pointerRejection() {
            let board = Board()
            board.start = .border
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.drag(from: CGPoint(x: 90, y: 96), to: CGPoint(x: 310, y: 250), in: window)
            #expect(board.rejected == [NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("c"))])
            #expect(board.edits.isEmpty)
        }

        @Test("The drawn connector is the public geometry (CN-1)", .timeLimit(.minutes(1)))
        func drawnGeometry() {
            let board = Board()
            let recorder = Recorder()
            board.style = NoteConnectorStyle(route: .orthogonal, cornerRadius: 6)
            board.links = [Link(id: "ab", connection: NoteConnection(
                source: NoteEndpoint("a", port: NotePort.bottom), target: NoteEndpoint("b"), joints: [NoteJoint(CGPoint(x: 200, y: 220))]
            ))]
            board.selection = ["ab"]
            let window = Self.makeWindow(board, recorder: recorder)
            defer { window.close() }
            WindowHostedTests.waitUntil(in: window) { recorder.connectors.withLock { $0["ab"] != nil } }
            let bottom = NotePort.standard(size: board.items[0].frame.size).first { $0.name == NotePort.bottom }
            let geometry = NoteConnectorGeometry(
                source: (board.items[0].frame, .zero, bottom), target: (board.items[1].frame, .zero, nil),
                joints: board.links[0].connection.joints, style: board.style
            )
            // The viewport is the identity, so the highlighted screen path is the world path.
            let drawn = recorder.connectors.withLock { $0["ab"] }
            #expect(drawn?.description == geometry.line.description)
        }

        @Test("A dashed connector with a speed moves; one without does not (CN-5)", .timeLimit(.minutes(1)))
        func movingDash() async {
            func signature(_ window: NSWindow) -> [Bool] {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
                view.cacheDisplay(in: view.bounds, to: rep)
                let scale = CGFloat(rep.pixelsWide) / view.bounds.width
                return stride(from: 150, to: 250, by: 1).map { x in
                    guard let c = rep.colorAt(x: Int(CGFloat(x) * scale), y: Int(130 * scale))?.usingColorSpace(.deviceRGB) else { return false }
                    return c.redComponent > 0.6 && c.greenComponent < 0.5
                }
            }
            func run(speed: CGFloat) async -> (before: [Bool], after: [Bool]) {
                let board = Board()
                // 13 units per second against a period of 40: no delay up to 3 s returns it to
                // the same phase.
                board.style = NoteConnectorStyle(route: .straight, color: Color(red: 1, green: 0, blue: 0), lineWidth: 6, dash: [20, 20], dashSpeed: speed, targetMark: .none)
                board.links = [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))]
                let window = Self.makeWindow(board)
                defer { window.close() }
                await InkIntegrationTests.settle(.milliseconds(100), in: window)
                let before = signature(window)
                await InkIntegrationTests.settle(.milliseconds(400), in: window)
                return (before, signature(window))
            }
            let moving = await run(speed: 13)
            #expect(moving.before.contains(true) && moving.before.contains(false), "a dashed line is drawn")
            #expect(zip(moving.before, moving.after).filter { $0 != $1 }.count >= 2, "the pattern moved")
            let still = await run(speed: 0)
            #expect(still.before == still.after)
        }
    }
}
#endif
