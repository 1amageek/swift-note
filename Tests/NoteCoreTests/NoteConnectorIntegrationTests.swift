#if os(macOS)
import AppKit
import Observation
import Synchronization
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Connectors in a real `Note`: drawing, following, selection, deletion, connection
    /// drag and table row ports (Stage 2h).
    @Suite("Connectors (integration)")
    @MainActor
    struct NoteConnectorIntegrationTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var table: NoteTableContent?
            var parent: String?
            var isGroup = false
        }

        struct Link: Identifiable, Hashable {
            let id: String
            var connection: NoteConnection<String>
        }

        final class Recorder: Sendable {
            let last = Mutex<NoteSelectionContext<String>?>(nil)
        }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "a", frame: CGRect(x: 40, y: 40, width: 100, height: 60)),
                Item(id: "b", frame: CGRect(x: 300, y: 40, width: 100, height: 60)),
                Item(id: "c", frame: CGRect(x: 40, y: 200, width: 100, height: 60)),
            ]
            var links = [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))]
            var selection: Set<String> = []
            var edits: [NoteEdit<String>] = []
            var issues: [NoteIssue<String>] = []
            var rejects: Set<String> = []
            var route: NoteConnectorStyle.Route = .straight
            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let index = items.firstIndex(where: { $0.id == change.id }) { items[index].frame = change.after }
                }
                var routes: [NoteRouteChange<String>] = []
                if case .move(_, let moved, _) = edit { routes = moved }
                if case .reroute(let change) = edit { routes = [change] }
                for change in routes {
                    if let index = links.firstIndex(where: { $0.id == change.id }) { links[index].connection.joints = change.after }
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            let recorder: Recorder
            var body: some View {
                Note(selection: $board.selection) {
                    NoteContents(board.items, frame: \.frame) { item in
                        if let table = item.table {
                            NoteTable(content: .constant(table), font: .system(size: 13))
                        } else {
                            Color(white: 0.9)
                        }
                    }
                    .connectable { _ in true }
                    .parent(\.parent)
                    .container(\.isGroup)
                    .behindConnectors(\.isGroup)
                    NoteConnectors(board.links, connection: \.connection) { [route = board.route] _ in
                        NoteConnectorStyle(route: route, color: .red, lineWidth: 3, targetMark: .none)
                    }
                }
                .noteConnectionRule { [rejects = board.rejects] in
                        $0.source.content != $0.target.content && !rejects.contains($0.target.content)
                    }
                .noteSelectionDecoration { context, selection in
                        recorder.last.withLock { $0 = selection }
                        NoteSelectionDecoration.drawStandard(in: &context, selection, color: .blue)
                    }
                .onNoteEdit { board.apply($0) }
                .onNoteIssue { board.issues.append(contentsOf: $0) }
                .background(Color.white)
            }
        }

        static let size = CGSize(width: 480, height: 320)
        nonisolated(unsafe) static var eventNumber = 2_000

        static func makeWindow(_ board: Board, recorder: Recorder = Recorder()) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board, recorder: recorder))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        static func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) {
            eventNumber += 1
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: eventNumber, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) else { preconditionFailure("Could not create a mouse event") }
            NSApplication.shared.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        static func doubleClick(_ point: CGPoint, in window: NSWindow) {
            for count in 1...2 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    eventNumber += 1
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: eventNumber, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1
                    ) else { preconditionFailure("Could not create a mouse event") }
                    NSApplication.shared.sendEvent(event)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                }
            }
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        static func click(_ point: CGPoint, in window: NSWindow) {
            mouse(.leftMouseDown, point, in: window)
            mouse(.leftMouseUp, point, in: window)
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        /// Presses, moves in steps and stops before releasing.
        static func press(_ start: CGPoint, moveTo end: CGPoint, in window: NSWindow) {
            mouse(.leftMouseDown, start, in: window)
            for step in 1...8 {
                let t = CGFloat(step) / 8
                mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), in: window)
            }
            WindowHostedTests.waitUntil(timeout: 0.15, in: window) { false }
        }

        static func release(_ point: CGPoint, in window: NSWindow) {
            mouse(.leftMouseUp, point, in: window)
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        static func deleteKey(in window: NSWindow) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{7F}",
                charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51
            ) else { preconditionFailure("Could not create a key event") }
            window.sendEvent(event)
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        /// Pixels of the system red (about 0.92, 0.30, 0.27) inside a rectangle.
        static func red(in window: NSWindow, _ rect: CGRect) -> Int {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            var count = 0
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.redComponent > 0.8, c.greenComponent < 0.45, c.blueComponent < 0.45 { count += 1 }
                }
            }
            return count
        }

        @Test("A connector is drawn between its contents and follows a drag in the same pass", .timeLimit(.minutes(1)))
        func drawsAndFollows() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(Self.red(in: window, CGRect(x: 200, y: 60, width: 40, height: 20)) > 20, "drawn between a and b")
            #expect(Self.red(in: window, CGRect(x: 200, y: 150, width: 40, height: 30)) == 0)
            // Drag a down by 120: the line now runs from (140, 190) to (300, 70).
            Self.press(CGPoint(x: 90, y: 70), moveTo: CGPoint(x: 90, y: 190), in: window)
            #expect(Self.red(in: window, CGRect(x: 210, y: 120, width: 20, height: 20)) > 10, "follows the dragged content")
            Self.release(CGPoint(x: 90, y: 190), in: window)
            #expect(board.items[0].frame.minY == 160)
        }

        @Test("Clicking a connector selects it; Delete names it, and deleting a content names its connectors", .timeLimit(.minutes(1)))
        func selectAndDelete() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.click(CGPoint(x: 220, y: 72), in: window)
            #expect(board.selection == ["ab"])
            Self.deleteKey(in: window)
            #expect(board.edits.last == .delete(["ab"]))
            Self.click(CGPoint(x: 90, y: 70), in: window)
            #expect(board.selection == ["a"])
            Self.deleteKey(in: window)
            #expect(board.edits.last == .delete(["a", "ab"]))
        }

        @Test("Dragging from a port to a content connects; to empty space or a rejected target it does not", .timeLimit(.minutes(1)))
        func connectDrag() {
            let board = Board()
            let recorder = Recorder()
            let window = Self.makeWindow(board, recorder: recorder)
            defer { window.close() }
            Self.click(CGPoint(x: 90, y: 230), in: window)
            #expect(board.selection == ["c"])
            // Its ports are affordances now (Stage 3i UI-4): the decoration gets none while
            // idle, and the drag below starts from the standard port view.
            #expect(recorder.last.withLock { $0?.ports.isEmpty } == true)

            // c's trailing port is at (140, 230).
            Self.press(CGPoint(x: 140, y: 230), moveTo: CGPoint(x: 350, y: 75), in: window)
            #expect(recorder.last.withLock { $0?.draft?.target } == "b")
            #expect(recorder.last.withLock { $0?.draft?.isAccepted } == true)
            Self.release(CGPoint(x: 350, y: 75), in: window)
            #expect(board.edits.last == .connect(NoteConnection(source: NoteEndpoint("c", port: NotePort.trailing), target: NoteEndpoint("b"))))
            let count = board.edits.count

            Self.click(CGPoint(x: 90, y: 230), in: window)
            Self.press(CGPoint(x: 140, y: 230), moveTo: CGPoint(x: 250, y: 300), in: window)
            Self.release(CGPoint(x: 250, y: 300), in: window)
            #expect(board.edits.count == count, "nothing for empty space")

            board.rejects = ["b"]
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
            Self.click(CGPoint(x: 90, y: 230), in: window)
            Self.press(CGPoint(x: 140, y: 230), moveTo: CGPoint(x: 350, y: 75), in: window)
            #expect(recorder.last.withLock { $0?.draft?.isAccepted } == false)
            Self.release(CGPoint(x: 350, y: 75), in: window)
            #expect(board.edits.count == count, "nothing for a rejected target")
        }

        @Test("A connector to a table row port ends at the middle of that row's side", .timeLimit(.minutes(1)))
        func tableRowPort() {
            let board = Board()
            board.items.append(Item(id: "t", frame: CGRect(x: 300, y: 150, width: 270, height: 78),
                                    table: NoteTableContent(rows: 3, columns: 3, columnWidth: 90, rowHeight: 26, headerRowCount: 0)))
            board.links = [Link(id: "at", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("t", port: NoteTable.port(row: 1, side: .leading))))]
            board.selection = ["at"]
            let recorder = Recorder()
            let window = Self.makeWindow(board, recorder: recorder)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 1, in: window) { recorder.last.withLock { $0?.connectors.first?.path.boundingRect.maxY } == 189 }
            let bounds = recorder.last.withLock { $0?.connectors.first?.path.boundingRect }
            #expect(bounds?.maxX == 300, "ends on the table's leading side: \(String(describing: bounds))")
            #expect(bounds?.maxY == 189, "at row 1's middle (150 + 26 + 13): \(String(describing: bounds))")
        }

        @Test("A connector to a missing content is reported and not drawn (C-1)", .timeLimit(.minutes(1)))
        func dangling() {
            let board = Board()
            board.links = [Link(id: "ax", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("x")))]
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.issues == [.danglingConnector("ax")])
            #expect(Self.red(in: window, CGRect(x: 0, y: 0, width: 480, height: 320)) == 0)
        }

        // MARK: - Contents behind the connectors (Stage 2b Z-1..Z-3)

        /// a ── b inside the opaque group g, which is in front of them in the data.
        static func groupBoard() -> Board {
            let board = Board()
            board.items[0].parent = "g"
            board.items[1].parent = "g"
            board.items.append(Item(id: "g", frame: CGRect(x: 20, y: 20, width: 400, height: 120), isGroup: true))
            return board
        }

        @Test("A connector over a container is drawn and pressed before it; the container is pressed elsewhere (Z-1, Z-2)", .timeLimit(.minutes(1)))
        func connectorOverContainer() {
            let board = Self.groupBoard()
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(Self.red(in: window, CGRect(x: 200, y: 60, width: 40, height: 20)) > 20, "drawn over the group")
            Self.click(CGPoint(x: 220, y: 72), in: window)
            #expect(board.selection == ["ab"], "the connector, not the group under it")
            Self.click(CGPoint(x: 220, y: 110), in: window)
            #expect(board.selection == ["g"])
            Self.click(CGPoint(x: 90, y: 70), in: window)
            #expect(board.selection == ["a"], "a member before both")
            Self.press(CGPoint(x: 220, y: 110), moveTo: CGPoint(x: 220, y: 150), in: window)
            Self.release(CGPoint(x: 220, y: 150), in: window)
            #expect(board.items.map(\.frame.minY) == [80, 80, 200, 60], "the group moves with its members")
        }

        @Test("A dragged or resized container keeps the connectors of its members visible (Z-3)", .timeLimit(.minutes(1)))
        func draggedContainerKeepsConnectors() {
            let board = Self.groupBoard()
            board.links.append(Link(id: "ac", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("c"))))
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.press(CGPoint(x: 220, y: 110), moveTo: CGPoint(x: 220, y: 140), in: window)
            #expect(Self.red(in: window, CGRect(x: 200, y: 90, width: 40, height: 20)) > 20, "between members, over the dragged group")
            // From a's bottom (90, 130) to c's top (90, 200): over the group until 170.
            #expect(Self.red(in: window, CGRect(x: 80, y: 140, width: 20, height: 20)) > 20, "to an outside content, over the dragged group")
            Self.release(CGPoint(x: 220, y: 140), in: window)
            #expect(Self.red(in: window, CGRect(x: 200, y: 90, width: 40, height: 20)) > 20, "at rest again")
            #expect(board.selection == ["g"])

            // Its bottom trailing corner is at (420, 170).
            Self.press(CGPoint(x: 420, y: 170), moveTo: CGPoint(x: 440, y: 190), in: window)
            #expect(Self.red(in: window, CGRect(x: 200, y: 90, width: 40, height: 20)) > 20, "between members, over the resized group")
            Self.release(CGPoint(x: 440, y: 190), in: window)
            #expect(board.items[3].frame == CGRect(x: 20, y: 50, width: 420, height: 140))
        }

        // MARK: - Joints (Stage 2i)

        @Test("A selected connector shows its joints; dragging one, inserting one and removing one each emit one reroute", .timeLimit(.minutes(1)))
        func joints() {
            let board = Board()
            board.links[0].connection.joints = [NoteJoint(CGPoint(x: 220, y: 160))]
            let recorder = Recorder()
            let window = Self.makeWindow(board, recorder: recorder)
            defer { window.close() }
            // Before selecting: the selection highlight would tint the line.
            #expect(Self.red(in: window, CGRect(x: 210, y: 150, width: 20, height: 12)) > 10, "the route passes through the joint")
            board.selection = ["ab"]
            WindowHostedTests.waitUntil(timeout: 0.5, in: window) { recorder.last.withLock { $0?.joints.isEmpty == false } }
            #expect(recorder.last.withLock { $0?.joints } == [CGPoint(x: 220, y: 160)])
            #expect(recorder.last.withLock { $0?.jointInserts.count } == 2)

            Self.press(CGPoint(x: 220, y: 160), moveTo: CGPoint(x: 240, y: 220), in: window)
            #expect(recorder.last.withLock { $0?.phase } == .movingJoint)
            Self.release(CGPoint(x: 240, y: 220), in: window)
            #expect(board.edits.last == .reroute(NoteRouteChange(id: "ab", before: [NoteJoint(CGPoint(x: 220, y: 160))], after: [NoteJoint(CGPoint(x: 240, y: 220))])))
            #expect(board.selection == ["ab"])

            // Insert on the first segment, from a's border toward (240, 220).
            guard let insert = recorder.last.withLock({ $0?.jointInserts.first }) else {
                Issue.record("no insert handle")
                return
            }
            Self.press(insert, moveTo: CGPoint(x: insert.x, y: insert.y + 40), in: window)
            Self.release(CGPoint(x: insert.x, y: insert.y + 40), in: window)
            #expect(board.links[0].connection.joints.count == 2)
            #expect(board.links[0].connection.joints.first?.point == CGPoint(x: insert.x, y: insert.y + 40))

            Self.doubleClick(CGPoint(x: 240, y: 220), in: window)
            #expect(board.links[0].connection.joints == [NoteJoint(CGPoint(x: insert.x, y: insert.y + 40))])
            if case .reroute = board.edits.last {} else { Issue.record("removal is a reroute") }
        }

        @Test("Dragging both ends of a connector moves its joints in the same edit (J-5)", .timeLimit(.minutes(1)))
        func jointsFollowBothEnds() {
            let board = Board()
            board.links[0].connection.joints = [NoteJoint(CGPoint(x: 220, y: 160))]
            board.selection = ["a", "b"]
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.press(CGPoint(x: 90, y: 70), moveTo: CGPoint(x: 90, y: 110), in: window)
            #expect(Self.red(in: window, CGRect(x: 210, y: 190, width: 20, height: 12)) > 10, "the joint follows during the drag")
            Self.release(CGPoint(x: 90, y: 110), in: window)
            guard case .move(let changes, let routes, _) = board.edits.last else {
                Issue.record("expected one move edit")
                return
            }
            #expect(changes.count == 2)
            #expect(routes == [NoteRouteChange(id: "ab", before: [NoteJoint(CGPoint(x: 220, y: 160))], after: [NoteJoint(CGPoint(x: 220, y: 200))])])
            #expect(board.edits.count == 1)
        }
    }
}
#endif
