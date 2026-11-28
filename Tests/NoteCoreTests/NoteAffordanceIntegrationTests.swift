#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3i UI-1..UI-5 on a real `Note`: replaced affordance layers with real events,
    /// and the actions of `NoteAffordanceContext`.
    @Suite("Note affordances (integration)")
    @MainActor
    struct NoteAffordanceIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable { let id: String; var frame: CGRect; var locked = false }
        struct Link: Identifiable, Hashable { let id: String; var connection: NoteConnection<String> }

        enum Layer { case standard, gripOnly, none, recording, idleOnlyGrip }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "a", frame: CGRect(x: 60, y: 60, width: 120, height: 80)),
                Item(id: "b", frame: CGRect(x: 260, y: 60, width: 100, height: 80)),
                Item(id: "c", frame: CGRect(x: 60, y: 200, width: 80, height: 60), locked: true),
            ]
            var links = [Link(id: "ab", connection: NoteConnection(
                source: NoteEndpoint("a"), target: NoteEndpoint("b"), joints: [NoteJoint(CGPoint(x: 220, y: 40))]
            ))]
            var selection: Set<String> = ["a"]
            var editing: String?
            var readOnly = false
            var allowsContentInteraction = true
            var edits: [NoteEdit<String>] = []
            var events: [NoteInteractionEvent<String>] = []
            @ObservationIgnored var context: NoteAffordanceContext<String>?

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].frame = change.after }
                }
                if case .reroute(let route) = edit, let i = links.firstIndex(where: { $0.id == route.id }) {
                    links[i].connection.joints = route.after
                }
            }
        }

        /// A grip inside one corner: only the bottom-trailing corner, 10 points inside it.
        struct Grip: View {
            let context: NoteAffordanceContext<String>
            var body: some View {
                if let content = context.resizable, !content.isEdited {
                    Circle().fill(Color(red: 0, green: 0.8, blue: 0))
                        .frame(width: 14, height: 14)
                        .contentShape(Circle())
                        .position(content.point(of: .bottomTrailing, inset: 10))
                        .noteAffordanceDrag { point in
                            context.resize.begin(content.id, handle: .bottomTrailing, at: point)
                        } update: { context.resize.update(to: $0) } end: { context.resize.end() } cancel: { context.resize.cancel() }
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            let layer: Layer
            var body: some View {
                let note = Note(selection: $board.selection, editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { _ in Color(white: 0.85) }
                        .editable { _ in true }
                        .connectable { $0.id != "c" }
                        .locked { $0.locked }
                    NoteConnectors(board.links, connection: \.connection)
                }
                .noteConfiguration({
                    var configuration = NoteConfiguration()
                    configuration.isReadOnly = board.readOnly
                    configuration.allowsContentInteraction = board.allowsContentInteraction
                    return configuration
                }())
                .onNoteEdit { board.apply($0) }
                .onNoteInteraction { board.events.append($0) }
                switch layer {
                case .standard:
                    note.background(Color.white)
                case .gripOnly:
                    note.noteAffordances { Grip(context: $0) }.background(Color.white)
                case .none:
                    note.noteAffordances { _ in EmptyView() }.background(Color.white)
                case .idleOnlyGrip:
                    // An app layer that hides its grip once the resize runs.
                    note.noteAffordances { context in
                        if context.selection.phase == .idle { Grip(context: context) }
                    }
                    .background(Color.white)
                case .recording:
                    note.noteAffordances { context in
                        let _ = { board.context = context }()
                        NoteStandardAffordances(context)
                    }
                    .background(Color.white)
                }
            }
        }

        static func makeWindow(_ board: Board, layer: Layer) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board, layer: layer))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        static func lastResize(_ board: Board) -> CGRect? {
            if case .resize(let change) = board.edits.last { change.after } else { nil }
        }

        @Test("The standard affordances resize from a corner (UI-1)", .timeLimit(.minutes(1)))
        func standard() {
            let board = Board()
            let window = Self.makeWindow(board, layer: .standard)
            defer { window.close() }
            let corner = NoteExtensionPointTests.color(in: window, at: CGPoint(x: 178, y: 138))
            #expect(corner.r > 0.95 && corner.g > 0.95, "the white handle is drawn: \(corner)")
            Base.drag(from: CGPoint(x: 180, y: 140), to: CGPoint(x: 200, y: 160), in: window)
            #expect(Self.lastResize(board) == CGRect(x: 60, y: 60, width: 140, height: 100))
        }

        @Test("A grip-only layer resizes from its grip inside the content; the corners have no handle (UI-1)", .timeLimit(.minutes(1)))
        func gripOnly() {
            let board = Board()
            let window = Self.makeWindow(board, layer: .gripOnly)
            defer { window.close() }
            // The grip is 10 points inside the bottom-trailing corner (180, 140): (170, 130).
            let grip = NoteExtensionPointTests.color(in: window, at: CGPoint(x: 170, y: 130))
            #expect(grip.g > 0.6 && grip.g > grip.r + 0.25, "\(grip)")
            Base.drag(from: CGPoint(x: 170, y: 130), to: CGPoint(x: 190, y: 150), in: window)
            #expect(Self.lastResize(board) == CGRect(x: 60, y: 60, width: 140, height: 100))
            // The top-leading corner, just inside: a move, not a resize.
            board.edits = []
            Base.drag(from: CGPoint(x: 63, y: 63), to: CGPoint(x: 73, y: 73), in: window)
            guard case .move = board.edits.last else {
                Issue.record("expected a move, got \(board.edits)")
                return
            }
        }

        @Test("Suspended content interaction and read-only notes offer no affordance: a corner and a joint do nothing (UI-3, T-3, RO-1)", .timeLimit(.minutes(1)))
        func disabled() async throws {
            let board = Board()
            board.allowsContentInteraction = false
            let window = Self.makeWindow(board, layer: .recording)
            defer { window.close() }
            #expect(board.context?.isEnabled == false)
            // Inside the corner handle's square (176...184): the content's gray, no handle.
            let corner = NoteExtensionPointTests.color(in: window, at: CGPoint(x: 178, y: 138))
            #expect(corner.r < 0.95, "no handle drawn: \(corner)")
            Base.drag(from: CGPoint(x: 180, y: 140), to: CGPoint(x: 200, y: 160), in: window)
            #expect(board.edits.isEmpty, "\(board.edits)")
            #expect(board.context?.resize.begin("a", handle: .bottomTrailing, at: CGPoint(x: 180, y: 140)) == false)
            #expect(board.context?.joint.remove("ab", index: 0) == false, "no removal while suspended")
            #expect(board.links[0].connection.joints.count == 1)
            board.allowsContentInteraction = true
            board.readOnly = true
            board.selection = ["ab"]
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            Base.drag(from: CGPoint(x: 220, y: 40), to: CGPoint(x: 240, y: 30), in: window)
            #expect(!board.edits.contains { if case .reroute = $0 { true } else { false } })
            #expect(board.context?.joint.begin("ab", index: 0, at: CGPoint(x: 220, y: 40)) == false)
        }

        @Test("An affordance hidden during its drag: SwiftUI keeps its gesture to the end, the drag completes once, and the note is not left busy (UI-3)", .timeLimit(.minutes(1)))
        func disappearingAffordance() async {
            let board = Board()
            let window = Self.makeWindow(board, layer: .idleOnlyGrip)
            defer { window.close() }
            func green(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.g > 0.6 && c.g > c.r + 0.25 }
            #expect(green(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 170, y: 130))))
            // Press the grip and move; let the main actor render the resize.
            Base.mouse(.leftMouseDown, CGPoint(x: 170, y: 130), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 175, y: 135), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 180, y: 140), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            // The app's layer removed the grip during the resize.
            #expect(!green(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 180, y: 140))))
            #expect(!green(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 170, y: 130))))
            // The drag goes on and ends.
            for step in 1...4 { Base.mouse(.leftMouseDragged, CGPoint(x: 180 + 5 * CGFloat(step), y: 140 + 5 * CGFloat(step)), in: window) }
            Base.mouse(.leftMouseUp, CGPoint(x: 200, y: 160), in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            // Observed on macOS: the gesture outlives the hidden view (its `onDisappear` comes
            // after `onEnded`), so the resize ends normally, once.
            #expect(Self.lastResize(board) == CGRect(x: 60, y: 60, width: 150, height: 110), "\(board.edits)")
            #expect(board.edits.filter { if case .resize = $0 { true } else { false } }.count == 1)
            Base.drag(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 110, y: 110), in: window)
            guard case .move = board.edits.last else {
                Issue.record("the note stayed busy: \(board.edits)")
                return
            }
        }

        @Test("Each action ends or cancels only its own kind of interaction (UI-3)", .timeLimit(.minutes(1)))
        func scopedActions() throws {
            let board = Board()
            board.selection = ["ab"]
            let window = Self.makeWindow(board, layer: .recording)
            defer { window.close() }
            let context = try #require(board.context)
            #expect(context.joint.begin("ab", index: 0, at: CGPoint(x: 220, y: 40)))
            context.resize.update(to: CGPoint(x: 300, y: 300))
            context.resize.end()
            context.connect.cancel()
            #expect(board.edits.isEmpty, "a resize or connect action does not touch a joint drag")
            context.joint.update(to: CGPoint(x: 230, y: 50))
            context.joint.end()
            #expect(board.links[0].connection.joints == [NoteJoint(CGPoint(x: 230, y: 50))])
        }

        @Test("An empty layer offers nothing: corners and joints are not handles; NoteCore hit-tests none (UI-1)", .timeLimit(.minutes(1)))
        func none() {
            let board = Board()
            board.selection = ["ab"]
            let window = Self.makeWindow(board, layer: .none)
            defer { window.close() }
            // The selected connector's joint at (220, 40): no joint drag, no reroute.
            Base.drag(from: CGPoint(x: 220, y: 40), to: CGPoint(x: 240, y: 30), in: window)
            #expect(!board.edits.contains { if case .reroute = $0 { true } else { false } })
            board.selection = ["a"]
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
            Base.drag(from: CGPoint(x: 180, y: 140), to: CGPoint(x: 200, y: 160), in: window)
            #expect(Self.lastResize(board) == nil)
        }

        @Test("Resize actions: refusals, cancel without an edit, an edited content stops being edited (UI-3)", .timeLimit(.minutes(1)))
        func resizeActions() async throws {
            let board = Board()
            let window = Self.makeWindow(board, layer: .recording)
            defer { window.close() }
            var context = try #require(board.context)
            #expect(!context.resize.begin("missing", handle: .bottomTrailing, at: .zero))
            #expect(!context.resize.begin("c", handle: .bottomTrailing, at: CGPoint(x: 140, y: 260)), "locked")
            // A trailing-edge resize through the actions, then a cancel: no edit.
            #expect(context.resize.begin("a", handle: .trailing, at: CGPoint(x: 180, y: 100)))
            #expect(!context.resize.begin("b", handle: .trailing, at: .zero), "another interaction runs")
            context.resize.update(to: CGPoint(x: 230, y: 130))
            context.resize.cancel()
            #expect(board.edits.isEmpty)
            #expect(context.resize.begin("a", handle: .trailing, at: CGPoint(x: 180, y: 100)))
            context.resize.update(to: CGPoint(x: 230, y: 130))
            context.resize.end()
            #expect(Self.lastResize(board) == CGRect(x: 60, y: 60, width: 170, height: 80))
            // An edited content stops being edited first.
            board.editing = "a"
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            context = try #require(board.context)
            #expect(context.resizable?.isEdited == true)
            #expect(context.resize.begin("a", handle: .bottomTrailing, at: CGPoint(x: 230, y: 140)))
            #expect(board.editing == nil)
            context.resize.cancel()
            board.readOnly = true
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            context = try #require(board.context)
            #expect(!context.resize.begin("a", handle: .bottomTrailing, at: CGPoint(x: 230, y: 140)), "read-only")
        }

        @Test("Joint and connect actions: move, insert without a move, remove, and a draft to a target (UI-3)", .timeLimit(.minutes(1)))
        func jointAndConnectActions() async throws {
            let board = Board()
            board.selection = ["ab"]
            let window = Self.makeWindow(board, layer: .recording)
            defer { window.close() }
            var context = try #require(board.context)
            #expect(context.connector?.id == "ab" && context.connector?.joints.count == 1)
            #expect(!context.joint.begin("ab", index: 3, at: .zero), "no such joint")
            #expect(context.joint.begin("ab", index: 0, at: CGPoint(x: 220, y: 40)))
            context.joint.update(to: CGPoint(x: 230, y: 50))
            context.joint.end()
            #expect(board.links[0].connection.joints == [NoteJoint(CGPoint(x: 230, y: 50))])
            // Inserting without a move changes nothing (J-3).
            let count = board.edits.count
            #expect(context.joint.begin("ab", index: 0, insert: true, at: CGPoint(x: 100, y: 40)))
            context.joint.end()
            #expect(board.edits.count == count)
            #expect(context.joint.remove("ab", index: 0))
            #expect(board.links[0].connection.joints.isEmpty)

            board.selection = ["a"]
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            context = try #require(board.context)
            #expect(!context.connect.begin(from: NoteEndpoint("c"), at: CGPoint(x: 100, y: 230)), "not connectable")
            let trailing = try #require(context.ports.first { $0.endpoint.port == NotePort.trailing })
            #expect(context.connect.begin(from: trailing.endpoint, at: trailing.point))
            context.connect.update(to: CGPoint(x: 310, y: 100))
            context.connect.end()
            guard case .connect(let connection) = board.edits.last else {
                Issue.record("expected a connect edit, got \(String(describing: board.edits.last))")
                return
            }
            #expect(connection.source == NoteEndpoint("a", port: NotePort.trailing) && connection.target.content == "b")
        }
    }
}
#endif
