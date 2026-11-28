#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3d on a real `Note` with window events: taps, the content interaction switch,
    /// hover, drag regions, connector accessories and overlays.
    @Suite("Note input (integration)")
    @MainActor
    struct NoteInputIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable { let id: String; var frame: CGRect }
        struct Link: Identifiable, Hashable { let id: String; var connection: NoteConnection<String> }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "a", frame: CGRect(x: 40, y: 40, width: 100, height: 80)),
                Item(id: "b", frame: CGRect(x: 260, y: 40, width: 100, height: 80)),
            ]
            var links = [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))]
            var selection: Set<String> = []
            var editing: String?
            var configuration = NoteConfiguration()
            var taps: [NoteTap<String>] = []
            var edits: [NoteEdit<String>] = []
            var hovered: [String: Bool] = [:]
            var overlayClicks = 0
            var showsAccessory = true
            var viewport = Viewport()

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].frame = change.after }
                }
            }
        }

        /// A card with a header that is its drag region; it reports whether it is hovered.
        struct Card: View {
            let item: Item
            let board: Board
            @Environment(\.isNoteHovered) private var isHovered
            var body: some View {
                VStack(spacing: 0) {
                    Color(white: 0.5).frame(height: 20).noteDragRegion()
                    Color(white: 0.8)
                }
                .onChange(of: isHovered, initial: true) { _, hovered in board.hovered[item.id] = hovered }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection, editing: $board.editing, viewport: $board.viewport) {
                    NoteContents(board.items, frame: \.frame) { item in Card(item: item, board: board) }
                        .editable { _ in true }
                    NoteConnectors(board.links, connection: \.connection)
                }
                .noteConfiguration(board.configuration)
                .noteConnectorAccessory { _ in
                    if board.showsAccessory {
                        Circle().fill(Color(red: 0, green: 1, blue: 0)).frame(width: 24, height: 24)
                    }
                }
                .noteOverlay(alignment: .bottomTrailing) {
                    Button("Overlay") { board.overlayClicks += 1 }
                        .buttonStyle(.plain)
                        .frame(width: 80, height: 30)
                        .background(Color(red: 0, green: 0, blue: 1))
                }
                .onNoteTap { board.taps.append($0) }
                .onNoteEdit { board.apply($0) }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.acceptsMouseMovedEvents = true
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        static var eventNumber = 50_000

        static func event(_ type: NSEvent.EventType, _ point: CGPoint, clickCount: Int = 1, in window: NSWindow) {
            eventNumber += 1
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: point.x, y: Base.size.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: eventNumber, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1
            ) else { preconditionFailure("Could not create a mouse event") }
            NSApplication.shared.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        static func click(_ point: CGPoint, in window: NSWindow) {
            event(.leftMouseDown, point, in: window)
            event(.leftMouseUp, point, in: window)
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        static func doubleClick(_ point: CGPoint, in window: NSWindow) {
            for count in 1...2 {
                event(.leftMouseDown, point, clickCount: count, in: window)
                event(.leftMouseUp, point, clickCount: count, in: window)
            }
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        static func scroll(_ dx: Int32, at point: CGPoint, in window: NSWindow) {
            guard let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0) else {
                preconditionFailure("Could not create a scroll-wheel event")
            }
            let frame = window.frame
            let screenHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
            let content = window.contentLayoutRect
            cgEvent.location = CGPoint(x: frame.minX + point.x, y: screenHeight - (frame.minY + content.maxY - point.y))
            guard let event = NSEvent(cgEvent: cgEvent) else { preconditionFailure("Could not convert the scroll event") }
            window.sendEvent(event)
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
        }

        @Test("Taps report what they landed on, where, and their count; a drag is no tap (T-1)", .timeLimit(.minutes(1)))
        func taps() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.click(CGPoint(x: 90, y: 100), in: window)
            Self.click(CGPoint(x: 200, y: 80), in: window)
            Self.click(CGPoint(x: 200, y: 220), in: window)
            #expect(board.taps.map(\.target) == [.content("a"), .connector("ab"), .empty])
            #expect(board.taps.map(\.count) == [1, 1, 1])
            #expect(board.taps.last?.location == CGPoint(x: 200, y: 220))
            board.taps = []
            // Away from the label point, where the selected connector's accessory takes clicks.
            Self.doubleClick(CGPoint(x: 170, y: 80), in: window)
            #expect(board.taps.last == NoteTap(target: .connector("ab"), location: CGPoint(x: 170, y: 80), count: 2))
            #expect(board.taps.filter { $0.count == 2 }.count == 1)
            #expect(board.taps.count == 2, "the first click and the double click; the second press is no single tap")
            // On the selected connector's insert handle (its middle), without an accessory
            // there: the handle is an affordance, so the clicks are not taps of the note
            // (Stage 3i UI-4).
            board.showsAccessory = false
            board.taps = []
            // A separate action after the previous double click (its press pairing window
            // and gesture state end first, as between a person's actions).
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            // Between the clicks the main actor runs (the gesture state of the first click
            // is reset by SwiftUI there; a nested run loop would starve it).
            Self.event(.leftMouseDown, CGPoint(x: 200, y: 80), clickCount: 1, in: window)
            Self.event(.leftMouseUp, CGPoint(x: 200, y: 80), clickCount: 1, in: window)
            await InkIntegrationTests.settle(.milliseconds(100), in: window)
            Self.event(.leftMouseDown, CGPoint(x: 200, y: 80), clickCount: 2, in: window)
            Self.event(.leftMouseUp, CGPoint(x: 200, y: 80), clickCount: 2, in: window)
            await InkIntegrationTests.settle(.milliseconds(100), in: window)
            #expect(board.taps.isEmpty, "\(board.taps)")
            Base.drag(from: CGPoint(x: 90, y: 100), to: CGPoint(x: 120, y: 140), in: window)
            #expect(board.taps.isEmpty, "a drag is no tap")
        }

        @Test("With content interaction suspended, presses select and tap nothing; scrolling still pans (T-3)", .timeLimit(.minutes(1)))
        func suspended() async {
            let board = Board()
            board.configuration.allowsContentInteraction = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.click(CGPoint(x: 90, y: 100), in: window)
            Base.drag(from: CGPoint(x: 90, y: 100), to: CGPoint(x: 120, y: 140), in: window)
            #expect(board.selection.isEmpty && board.taps.isEmpty && board.edits.isEmpty)
            Self.scroll(-30, at: CGPoint(x: 200, y: 150), in: window)
            await InkIntegrationTests.settle(.seconds(1), in: window) { board.viewport.offset.x == -30 }
            #expect(board.viewport.offset.x == -30)
        }

        /// Reports what a content view reads.
        struct Probe: View {
            let record: (Bool, Bool) -> Void
            @Environment(\.isNoteHovered) private var isHovered
            @Environment(\.isNoteDropTarget) private var isDropTarget
            var body: some View {
                Color.gray.onChange(of: [isHovered, isDropTarget], initial: true) { _, values in record(values[0], values[1]) }
            }
        }

        @Test("A content view reads whether it is hovered or a drop target from the note's mirror (T-4)", .timeLimit(.minutes(1)))
        func hoverAndDropTarget() async {
            // `onContinuousHover` is driven by the window server's pointer tracking, which
            // synthesized events do not reach (a real pointer move would move the user's
            // cursor); the mirror and the scope the note gives each content are checked here.
            let mirror = SelectionMirror<String>()
            var seen: (hovered: Bool, dropTarget: Bool) = (false, false)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = NSHostingView(rootView: SelectionScope(id: "a", mirror: mirror, content: Probe { seen = ($0, $1) }))
            window.orderFrontRegardless()
            await InkIntegrationTests.settle(.milliseconds(100), in: window)
            #expect(seen == (false, false))
            mirror.hover("a")
            await InkIntegrationTests.settle(.milliseconds(100), in: window) { seen.hovered }
            #expect(seen == (true, false))
            mirror.hover("b")
            mirror.drop(over: "a")
            await InkIntegrationTests.settle(.milliseconds(100), in: window) { seen.dropTarget }
            #expect(seen == (false, true))
        }

        @Test("Dragging an edited content's drag region ends editing and moves it in one edit (T-5)", .timeLimit(.minutes(1)))
        func dragRegion() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.editing = "a"
            await InkIntegrationTests.settle(.milliseconds(500), in: window)
            // The header is the top 20 points of the card. The drag pauses after its start so
            // the edited content's live view goes away (editing ended) while it goes on.
            Self.event(.leftMouseDown, CGPoint(x: 90, y: 50), in: window)
            Self.event(.leftMouseDragged, CGPoint(x: 100, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            for step in 1...4 {
                let t = CGFloat(step) / 4
                Self.event(.leftMouseDragged, CGPoint(x: 100 + 20 * t, y: 60 + 30 * t), in: window)
            }
            Self.event(.leftMouseUp, CGPoint(x: 120, y: 90), in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            #expect(board.editing == nil)
            guard case .move(let moved, _, _) = board.edits.last else {
                Issue.record("expected a move, got \(board.edits)")
                return
            }
            #expect(moved.map(\.id) == ["a"])
            #expect(board.items[0].frame.origin == CGPoint(x: 70, y: 80))
        }

        @Test("A selected connector shows the app's accessory at its label point (T-6)", .timeLimit(.minutes(1)))
        func connectorAccessory() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Pure green reads back about (0.51, 0.97, 0.37) after the display's conversion.
            func green(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.g > 0.85 && c.r < 0.65 && c.b < 0.6 }
            #expect(!green(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 200, y: 80))))
            board.selection = ["ab"]
            await InkIntegrationTests.settle(.milliseconds(500), in: window)
            #expect(green(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 200, y: 80))))
        }

        @Test("An overlay takes clicks on its controls; scrolling over it pans the note (T-7)", .timeLimit(.minutes(1)))
        func overlay() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            // The overlay sits at the bottom-trailing corner: x 320...400, y 270...300.
            Self.click(CGPoint(x: 360, y: 285), in: window)
            #expect(board.overlayClicks == 1)
            #expect(board.taps.isEmpty, "the click went to the overlay, not the note")
            Self.scroll(-25, at: CGPoint(x: 360, y: 285), in: window)
            await InkIntegrationTests.settle(.seconds(1), in: window) { board.viewport.offset.x == -25 }
            #expect(board.viewport.offset.x == -25)
        }
    }

    /// Stage 3d T-2: the drop delegate's phases, target, acceptance and the observable
    /// drop target. SwiftUI's `DropInfo` cannot be made outside a drag session, so the
    /// delegate's phases are driven with locations and providers.
    @Suite("Note drops")
    @MainActor
    struct NoteDropTests {
        @Test("Phases reach the app with the target and world location; acceptance follows the app; the drop target is kept and cleared (T-2, T-4)")
        func phases() {
            var drops: [String] = []
            var target: NoteTarget<String>?
            let delegate = NoteDropDelegate<String>(
                types: [.plainText],
                handler: { drop in
                    switch drop {
                    case .entered(let t, let p, _): drops.append("entered \(t) \(p)")
                    case .updated(let t, _, _):
                        drops.append("updated \(t)")
                        return t != .empty
                    case .exited: drops.append("exited")
                    case .performed(let t, _, let providers): drops.append("performed \(t) \(providers.count)")
                    }
                    return true
                },
                locate: { point in (point.x < 100 ? .content("a") : .empty, CGPoint(x: point.x * 2, y: point.y * 2)) },
                setTarget: { target = $0 }
            )
            delegate.enter(at: CGPoint(x: 10, y: 10), providers: [])
            #expect(target == .content("a"))
            #expect(delegate.update(at: CGPoint(x: 20, y: 10), providers: []))
            #expect(!delegate.update(at: CGPoint(x: 200, y: 10), providers: []), "the app refuses empty space")
            #expect(target == .empty)
            delegate.exit()
            #expect(target == nil)
            #expect(delegate.perform(at: CGPoint(x: 30, y: 5), providers: [NSItemProvider(object: "x" as NSString)]))
            #expect(target == nil)
            #expect(drops == ["entered content(\"a\") (20.0, 20.0)", "updated content(\"a\")", "updated empty", "exited", "performed content(\"a\") 1"])
        }
    }
}
#endif
