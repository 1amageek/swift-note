#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

/// Drives a real `Note` in a window with synthesized mouse events and checks what
/// reaches the app: selection writes, edits and interaction events.
extension WindowHostedTests {
    @Suite("Note interaction (integration)")
    @MainActor
    struct NoteInteractionIntegrationTests {

    struct Card: Identifiable, Hashable {
        let id: String
        var frame: CGRect
    }

    @MainActor
    @Observable
    final class Board {
        var cards = [
            Card(id: "a", frame: CGRect(x: 40, y: 40, width: 80, height: 60)),
            Card(id: "b", frame: CGRect(x: 200, y: 40, width: 80, height: 60)),
        ]
        var selection: Set<String> = []
        var edits: [NoteEdit<String>] = []
        var events: [NoteInteractionEvent<String>] = []
        /// Whether the app has something to paste, and how many pastes it was asked for.
        var canPaste = true
        var pastes = 0
        /// Whether the app can copy, and what it copied and duplicated (SPEC, Copy).
        var canCopy = true
        var copied: [[String]] = []
        var duplicated: [[String]] = []
        /// The holds reported (SPEC, Holding Empty Space).
        var holds: [NoteHold] = []

        func apply(_ edit: NoteEdit<String>) {
            edits.append(edit)
            if case .delete(let ids) = edit {
                cards.removeAll { ids.contains($0.id) }
                selection.subtract(ids)
            }
            for change in edit.changes {
                if let index = cards.firstIndex(where: { $0.id == change.id }) {
                    cards[index].frame = change.after
                }
            }
        }
    }

    struct BoardView: View {
        @Bindable var board: Board
        /// The note takes holds on empty space.
        var takesHolds = false
        var body: some View {
            if takesHolds {
                note.onNoteHold { board.holds.append($0) }
            } else {
                note
            }
        }

        private var note: Note<String, some NoteContent<String>> {
            Note(selection: $board.selection) {
                NoteContents(board.cards, frame: \.frame) { card in
                    Text(card.id).frame(maxWidth: .infinity, maxHeight: .infinity).background(.gray.opacity(0.3))
                }
            }
            .onNoteEdit { board.apply($0) }
            .onNoteInteraction { board.events.append($0) }
            .onNotePaste(canPaste: { board.canPaste }, perform: { _ in board.pastes += 1 })
            .onNoteCopy(canCopy: { _ in board.canCopy }, copy: { board.copied.append($0); return true }, duplicate: { board.duplicated.append($0) })
        }
    }

    /// The first responder in the window's chain that answers `action`, as the menu finds
    /// its target (without making the test window key).
    static func target(of action: Selector, in window: NSWindow) -> NSResponder? {
        var responder = window.firstResponder
        while let current = responder {
            if current.responds(to: action) { return current }
            responder = current.nextResponder
        }
        return nil
    }

    static let size = CGSize(width: 400, height: 300)

    /// Test host that accepts first mouse so synthesized clicks reach a window that is
    /// not key (the test process is not the active app).
    final class FirstMouseHostingView<V: View>: NSHostingView<V> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    static func makeWindow(_ board: Board, takesHolds: Bool = false) -> NSWindow {
        SurfaceHostingTesting.acceptsFirstMouse = true
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: BoardView(board: board, takesHolds: takesHolds))
        window.orderFrontRegardless()
        settle(window)
        return window
    }

    static func settle(_ window: NSWindow) {
        for _ in 0..<8 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    /// Sends a mouse event at a point in the note's top-left-origin coordinates.
    static func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) {
        let location = NSPoint(x: point.x, y: size.height - point.y)
        guard var event = NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else {
            preconditionFailure("Could not create a mouse event")
        }
        // The NSEvent factory gives even right clicks button zero. SwiftUI then starts
        // a primary drag before AppKit delivers rightMouseDown to the host.
        if type == .rightMouseDown || type == .rightMouseDragged || type == .rightMouseUp {
            guard let raw = event.cgEvent else { preconditionFailure("Missing mouse event") }
            raw.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.right.rawValue))
            guard let secondary = NSEvent(cgEvent: raw) else { preconditionFailure("Invalid secondary event") }
            event = secondary
        }
        // NSApplication.sendEvent sets `currentEvent`, whose modifiers the note reads.
        NSApplication.shared.sendEvent(event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    static func drag(from start: CGPoint, to end: CGPoint, steps: Int = 8, in window: NSWindow) {
        mouse(.leftMouseDown, start, in: window)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), in: window)
        }
        mouse(.leftMouseUp, end, in: window)
        settle(window)
    }

    @Test("A click selects the content and emits no edit", .timeLimit(.minutes(1)))
    func clickSelects() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.mouse(.leftMouseDown, CGPoint(x: 60, y: 60), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 60, y: 60), in: window)
        WindowHostedTests.waitUntil(in: window) { board.events.count == 2 }
        #expect(board.selection == ["a"])
        #expect(board.edits.isEmpty)
        #expect(board.events == [.began(.drag(["a"])), .ended(.drag(["a"]), committed: true)])
    }

    @Test("A drag emits exactly one move edit with the app's frame as before", .timeLimit(.minutes(1)))
    func dragMoves() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.drag(from: CGPoint(x: 60, y: 60), to: CGPoint(x: 90, y: 100), in: window)
        WindowHostedTests.waitUntil(in: window) { !board.edits.isEmpty }
        #expect(board.edits.count == 1)
        guard case .move(let changes, _, _) = board.edits.first else { Issue.record("expected a move"); return }
        #expect(changes.map(\.id) == ["a"])
        #expect(changes.first?.before == CGRect(x: 40, y: 40, width: 80, height: 60))
        #expect(changes.first?.after == CGRect(x: 70, y: 80, width: 80, height: 60))
        #expect(board.cards[0].frame == CGRect(x: 70, y: 80, width: 80, height: 60))
    }

    @Test("Dragging the bottom-trailing handle of the selected content resizes it", .timeLimit(.minutes(1)))
    func handleResizes() {
        let board = Board()
        board.selection = ["a"]
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.drag(from: CGPoint(x: 120, y: 100), to: CGPoint(x: 150, y: 120), in: window)
        WindowHostedTests.waitUntil(in: window) { !board.edits.isEmpty }
        #expect(board.edits == [.resize(NoteFrameChange(
            id: "a", before: CGRect(x: 40, y: 40, width: 80, height: 60), after: CGRect(x: 40, y: 40, width: 110, height: 80)
        ))])
    }

    @Test("Dragging over empty space selects the contents under the rectangle", .timeLimit(.minutes(1)))
    func rectangleSelects() {
        let board = Board()
        board.selection = ["a"]
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.drag(from: CGPoint(x: 180, y: 10), to: CGPoint(x: 300, y: 200), in: window)
        WindowHostedTests.waitUntil(in: window) { board.selection == ["b"] }
        #expect(board.selection == ["b"])
        #expect(board.edits.isEmpty)
        #expect(board.events.last == .ended(.rectangleSelection, committed: true))
    }

    @Test("A click on empty space clears the selection", .timeLimit(.minutes(1)))
    func clickEmptyClears() {
        let board = Board()
        board.selection = ["a", "b"]
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.mouse(.leftMouseDown, CGPoint(x: 160, y: 250), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 160, y: 250), in: window)
        WindowHostedTests.waitUntil(in: window) { board.selection.isEmpty }
        #expect(board.selection.isEmpty)
    }

    /// Sends a key event to the window's first responder.
    static func key(_ keyCode: UInt16, _ characters: String, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ) else { preconditionFailure("Could not create a key event") }
        window.sendEvent(event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    @Test("Click then Delete emits one delete edit; the app removes the content", .timeLimit(.minutes(1)))
    func deleteKey() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.mouse(.leftMouseDown, CGPoint(x: 220, y: 60), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 220, y: 60), in: window)
        WindowHostedTests.waitUntil(in: window) { board.selection == ["b"] }
        Self.key(51, "\u{7F}", in: window)
        WindowHostedTests.waitUntil(in: window) { !board.edits.isEmpty }
        #expect(board.edits == [.delete(["b"])])
        #expect(board.cards.map(\.id) == ["a"])
    }

    @Test("After a click the surface takes the paste action and asks the app once; with nothing to paste it does not answer (SPEC, Paste)", .timeLimit(.minutes(1)))
    func pasteAction() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.mouse(.leftMouseDown, CGPoint(x: 160, y: 250), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 160, y: 250), in: window)
        let paste = #selector(NSText.paste(_:))
        WindowHostedTests.waitUntil(in: window) { Self.target(of: paste, in: window) != nil }
        let surface = Self.target(of: paste, in: window)
        #expect(surface != nil, "the surface answers the paste action")
        // As the menu does: Edit › Paste is validated on its target, and Command-V is the
        // item's key equivalent (an NSHostingView target disables it).
        let menu = NSMenu()
        let item = NSMenuItem(title: "Paste", action: paste, keyEquivalent: "v")
        item.target = surface
        menu.addItem(item)
        menu.update()
        #expect(item.isEnabled, "Edit › Paste is enabled")
        let commandV = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "v", charactersIgnoringModifiers: "v",
            isARepeat: false, keyCode: 9
        )
        #expect(commandV.map { menu.performKeyEquivalent(with: $0) } == true)
        #expect(board.pastes == 1, "Command-V pasted once")
        #expect(board.edits.isEmpty && board.selection.isEmpty, "the note itself emits no edit (P-2)")

        board.canPaste = false
        #expect(Self.target(of: paste, in: window) == nil, "nothing to paste: Edit › Paste finds no target and is disabled")
        #expect(window.firstResponder?.tryToPerform(paste, with: nil) == false)
        #expect(board.pastes == 1)
    }

    @Test("A secondary click on empty space begins a hold, its release ends it; on a content nothing (SPEC, Holding Empty Space)", .timeLimit(.minutes(1)))
    func secondaryClickHold() {
        let board = Board()
        let window = Self.makeWindow(board, takesHolds: true)
        defer { window.close() }
        Self.mouse(.rightMouseDown, CGPoint(x: 300, y: 200), in: window)
        Self.mouse(.rightMouseDragged, CGPoint(x: 320, y: 200), in: window)
        Self.mouse(.rightMouseUp, CGPoint(x: 330, y: 210), in: window)
        #expect(board.holds.map(\.phase) == [.began, .moved, .ended])
        #expect(board.holds.first?.location == CGPoint(x: 300, y: 200))
        #expect(board.holds.first?.worldLocation == CGPoint(x: 300, y: 200), "zoom 1, no offset")
        #expect(board.holds.last?.location == CGPoint(x: 330, y: 210))
        #expect(board.holds.allSatisfy { $0.source == .secondaryClick && $0.isPointer })

        Self.mouse(.rightMouseDown, CGPoint(x: 80, y: 70), in: window)
        Self.mouse(.rightMouseUp, CGPoint(x: 80, y: 70), in: window)
        #expect(board.holds.count == 3, "a secondary click on a content is no hold")
        #expect(board.selection.isEmpty && board.edits.isEmpty, "a hold writes no selection and emits no edit (H-2)")
    }

    @Test("Where a removed card was is empty for a secondary click; a card still there is not (SPEC, Holding Empty Space)", .timeLimit(.minutes(1)))
    func secondaryClickAfterRemoval() {
        let board = Board()
        let window = Self.makeWindow(board, takesHolds: true)
        defer { window.close() }
        board.apply(.delete(["a"]))
        Self.settle(window)
        Self.mouse(.rightMouseDown, CGPoint(x: 80, y: 70), in: window)
        Self.mouse(.rightMouseUp, CGPoint(x: 80, y: 70), in: window)
        #expect(board.holds.map(\.phase) == [.began, .ended], "card a is gone")
        Self.mouse(.rightMouseDown, CGPoint(x: 240, y: 70), in: window)
        Self.mouse(.rightMouseUp, CGPoint(x: 240, y: 70), in: window)
        #expect(board.holds.count == 2, "card b is still there")
    }

    @Test("A left click held still past the hold duration is a hold and no tap; one released at once is a tap (SPEC, Holding Empty Space)", .timeLimit(.minutes(1)))
    func heldClickHold() {
        let board = Board()
        board.selection = ["a"]
        let window = Self.makeWindow(board, takesHolds: true)
        defer { window.close() }
        Self.mouse(.leftMouseDown, CGPoint(x: 300, y: 200), in: window)
        WindowHostedTests.waitUntil(in: window) { !board.holds.isEmpty }
        Self.mouse(.leftMouseDragged, CGPoint(x: 340, y: 220), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 340, y: 220), in: window)
        Self.settle(window)
        #expect(board.holds.map(\.phase) == [.began, .moved, .ended])
        #expect(board.holds.first?.location == CGPoint(x: 300, y: 200))
        #expect(board.holds.allSatisfy { $0.source == .press })
        #expect(board.selection == ["a"], "the press's rectangle was cancelled: no tap cleared the selection")

        Self.mouse(.leftMouseDown, CGPoint(x: 300, y: 200), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 300, y: 200), in: window)
        Self.settle(window)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        #expect(board.holds.count == 3, "a click released at once is no hold")
        #expect(board.selection.isEmpty, "it is a tap on empty space")
    }

    @Test("Edit › Copy, Cut and a Duplicate item targeting the surface are enabled and act once by their keys; with nothing copyable they find no target (SPEC, Copy)", .timeLimit(.minutes(1)))
    func copyActions() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.mouse(.leftMouseDown, CGPoint(x: 80, y: 70), in: window)
        Self.mouse(.leftMouseUp, CGPoint(x: 80, y: 70), in: window)
        WindowHostedTests.waitUntil(in: window) { board.selection == ["a"] }
        let copy = #selector(NSText.copy(_:))
        let cut = #selector(NSText.cut(_:))
        let duplicate = #selector(SurfaceResponder.duplicate(_:))
        WindowHostedTests.waitUntil(in: window) { Self.target(of: copy, in: window) != nil }
        let surface = Self.target(of: copy, in: window)
        #expect(surface != nil && Self.target(of: cut, in: window) === surface && Self.target(of: duplicate, in: window) === surface)
        // As the menu does: the items are validated on their target and act by their keys.
        let menu = NSMenu()
        let items = [("Copy", copy, "c"), ("Duplicate", duplicate, "d"), ("Cut", cut, "x")].map { title, action, key in
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = surface
            menu.addItem(item)
            return item
        }
        menu.update()
        let enabled = items.map(\.isEnabled)
        #expect(enabled == [true, true, true], "Copy, Duplicate and Cut are enabled")
        for (key, code) in [("c", UInt16(8)), ("d", UInt16(2)), ("x", UInt16(7))] {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code
            )
            #expect(event.map { menu.performKeyEquivalent(with: $0) } == true, "Command-\(key)")
        }
        #expect(board.copied == [["a"], ["a"]], "copy, then the cut's copy")
        #expect(board.duplicated == [["a"]])
        #expect(board.edits == [.delete(["a"])], "the cut deleted what it copied, once")

        // Nothing selected now: no target, so the items are disabled.
        WindowHostedTests.waitUntil(in: window) { board.selection.isEmpty }
        #expect(Self.target(of: copy, in: window) == nil && Self.target(of: cut, in: window) == nil)
        board.selection = ["b"]
        board.canCopy = false
        #expect(Self.target(of: copy, in: window) == nil, "nothing copyable: Edit › Copy finds no target")

        // A text view inside has the keys: the surface answers none of them.
        board.canCopy = true
        let field = NSTextView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        #expect(Self.target(of: duplicate, in: window) == nil, "Duplicate does not reach the note through a text view")
        field.removeFromSuperview()
    }

    @Test("Overlapping contents: the later one in data order is in front and wins the click", .timeLimit(.minutes(1)))
    func zOrderIsDataOrder() {
        let board = Board()
        board.cards = [
            Card(id: "back", frame: CGRect(x: 40, y: 40, width: 120, height: 80)),
            Card(id: "front", frame: CGRect(x: 100, y: 80, width: 120, height: 80)),
        ]
        let window = Self.makeWindow(board)
        defer { window.close() }
        let overlap = CGPoint(x: 130, y: 100)
        Self.mouse(.leftMouseDown, overlap, in: window)
        Self.mouse(.leftMouseUp, overlap, in: window)
        WindowHostedTests.waitUntil(in: window) { !board.selection.isEmpty }
        #expect(board.selection == ["front"])

        // Bring "back" to front by reordering the app's data.
        board.cards.reverse()
        // The note re-indexes the new data on its next update; a click processed before
        // that would be hit-tested against the old order. Give the update time under load.
        WindowHostedTests.waitUntil(timeout: 0.5, in: window) { false }
        Self.mouse(.leftMouseDown, overlap, in: window)
        Self.mouse(.leftMouseUp, overlap, in: window)
        WindowHostedTests.waitUntil(in: window) { board.selection == ["back"] }
        #expect(board.selection == ["back"])
    }
}
}
#endif
