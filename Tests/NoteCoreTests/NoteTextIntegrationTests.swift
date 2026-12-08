#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

/// Places and edits text through a real `Note` in a window with synthesized events.
extension WindowHostedTests {
    @Suite("Note text editing (integration)")
    @MainActor
    struct NoteTextIntegrationTests {

    struct Item: Identifiable, Hashable {
        let id: String
        var frame: CGRect
        var text: String
        var isText: Bool
    }

    @MainActor
    @Observable
    final class Board {
        var items = [
            Item(id: "title", frame: CGRect(x: 40, y: 40, width: 160, height: 40), text: "Title", isText: true),
            Item(id: "card", frame: CGRect(x: 240, y: 40, width: 80, height: 60), text: "", isText: false),
        ]
        var selection: Set<String> = []
        var editing: String?
        /// Double clicks (taps of count 2).
        var doubleClicks: [NoteTap<String>] = []
        var edits: [NoteEdit<String>] = []
        var pastes = 0

        func text(for id: String) -> Binding<String> {
            Binding(
                get: { self.items.first { $0.id == id }?.text ?? "" },
                set: { newValue in
                    guard let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                    self.items[index].text = newValue
                }
            )
        }
    }

    struct BoardView: View {
        @Bindable var board: Board
        var body: some View {
            Note(selection: $board.selection, editing: $board.editing) {
                NoteContents(board.items, frame: \.frame) { item in
                    if item.isText {
                        NoteTextBox(text: board.text(for: item.id))
                    } else {
                        Color.gray.opacity(0.3)
                    }
                }
                .editable { $0.isText }
            }
            .onNoteTap { tap in if tap.count == 2 { board.doubleClicks.append(tap) } }
            .onNoteEdit { board.edits.append($0) }
            .onNotePaste(canPaste: { true }, perform: { _ in board.pastes += 1 })
        }
    }

    final class FirstMouseHostingView<V: View>: NSHostingView<V> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    static let size = CGSize(width: 400, height: 300)

    static func makeWindow(_ board: Board) -> NSWindow {
        SurfaceHostingTesting.acceptsFirstMouse = true
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: BoardView(board: board))
        window.orderFrontRegardless()
        settle(window)
        return window
    }

    static func settle(_ window: NSWindow) {
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    static func click(_ point: CGPoint, count: Int, in window: NSWindow) {
        for clickCount in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
                ) else { preconditionFailure("Could not create a mouse event") }
                // NSApplication.sendEvent sets `currentEvent`, whose modifiers the note reads.
        NSApplication.shared.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        settle(window)
    }

    /// Text views inside the window; the field editor among them while typing.
    static func textViews(in view: NSView) -> [NSTextView] {
        (view as? NSTextView).map { [$0] } ?? [] + view.subviews.flatMap { textViews(in: $0) }
    }

    /// Live editors of edited text boxes inside the window.
    static func editors(in view: NSView) -> [NoteTextEditor.FocusingTextView] {
        (view as? NoteTextEditor.FocusingTextView).map { [$0] } ?? [] + view.subviews.flatMap { editors(in: $0) }
    }

    @Test("Double click edits text; typing reaches the app; a press outside ends editing", .timeLimit(.minutes(1)))
    func editText() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        #expect(Self.editors(in: window.contentView!).isEmpty)

        Self.click(CGPoint(x: 80, y: 60), count: 2, in: window)
        WindowHostedTests.waitUntil(in: window) { board.editing == "title" && Self.editors(in: window.contentView!).count == 1 }
        #expect(board.editing == "title")
        #expect(board.selection == ["title"])
        #expect(board.doubleClicks.map(\.target) == [.content("title")])

        #expect(Self.editors(in: window.contentView!).count == 1, "the edited text box is mounted as a live view")
        let editors = Self.editors(in: window.contentView!)
        if let editor = editors.first {
            editor.selectAll(nil)
            editor.insertText("Hello", replacementRange: NSRange(location: NSNotFound, length: 0))
            WindowHostedTests.waitUntil(in: window) { board.items[0].text == "Hello" }
            #expect(board.items[0].text == "Hello")
        }

        Self.click(CGPoint(x: 200, y: 250), count: 1, in: window)
        WindowHostedTests.waitUntil(in: window) { board.editing == nil }
        #expect(board.editing == nil)
        // SwiftUI may keep the removed field (transparent) in the hierarchy for a while;
        // what matters is that it no longer receives typing.
        let surface = window.contentView!
        let focusInside = (window.firstResponder as? NSView).map { $0.isDescendant(of: surface) && $0 is NSTextView } ?? false
        #expect(!focusInside, "keyboard focus left the editor when editing ended")
        (window.firstResponder as? NSTextView)?.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
        Self.settle(window)
        #expect(board.items[0].text == "Hello")
        #expect(board.items[0].text == "Hello")
    }

    @Test("Two single clicks at different places are not a double click", .timeLimit(.minutes(1)))
    func separateClicksAreNotDoubleClick() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        // AppKit gives both presses clickCount 1: they are apart, so the system does not
        // count them as a double click, whatever their timing.
        Self.click(CGPoint(x: 200, y: 250), count: 1, in: window)
        Self.click(CGPoint(x: 80, y: 60), count: 1, in: window)
        WindowHostedTests.waitUntil(timeout: 0.6, in: window) { board.editing != nil || !board.doubleClicks.isEmpty }
        #expect(board.selection == ["title"])
        #expect(board.editing == nil)
        #expect(board.doubleClicks.isEmpty)

        // A real double click right after them still edits.
        Self.click(CGPoint(x: 80, y: 60), count: 2, in: window)
        WindowHostedTests.waitUntil(in: window) { board.editing == "title" }
        #expect(board.editing == "title")
        #expect(board.doubleClicks.map(\.target) == [.content("title")])
    }

    @Test("Double click on a non-editable content does not edit it", .timeLimit(.minutes(1)))
    func nonEditable() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.click(CGPoint(x: 270, y: 70), count: 2, in: window)
        WindowHostedTests.waitUntil(in: window) { !board.doubleClicks.isEmpty }
        #expect(board.editing == nil)
        #expect(board.doubleClicks.map(\.target) == [.content("card")])
    }

    @Test("Double click on empty space reports its world point", .timeLimit(.minutes(1)))
    func emptyDoubleClick() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.click(CGPoint(x: 120, y: 200), count: 2, in: window)
        WindowHostedTests.waitUntil(in: window) { !board.doubleClicks.isEmpty }
        #expect(board.doubleClicks == [NoteTap(target: .empty, location: CGPoint(x: 120, y: 200), count: 2)])
        #expect(board.editing == nil)
    }

    @Test("Delete while editing removes text, not the content (R-EDIT-4)", .timeLimit(.minutes(1)))
    func deleteWhileEditing() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.click(CGPoint(x: 80, y: 60), count: 2, in: window)
        WindowHostedTests.waitUntil(in: window) { board.editing == "title" && window.firstResponder is NSTextView }
        guard let editor = window.firstResponder as? NSTextView else {
            Issue.record("the edited text box did not take keyboard focus")
            return
        }
        editor.moveToEndOfDocument(nil)
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\u{7F}",
            charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51
        ) else { preconditionFailure("Could not create a key event") }
        window.sendEvent(event)
        WindowHostedTests.waitUntil(in: window) { board.items[0].text == "Titl" }
        #expect(board.items[0].text == "Titl")
        #expect(board.edits.isEmpty)
    }

    @Test("While a text is edited the paste action is the text's, not the note's (SPEC, Paste)", .timeLimit(.minutes(1)))
    func pasteWhileEditing() {
        let board = Board()
        let window = Self.makeWindow(board)
        defer { window.close() }
        Self.click(CGPoint(x: 80, y: 60), count: 2, in: window)
        WindowHostedTests.waitUntil(in: window) { board.editing == "title" && window.firstResponder is NSTextView }
        // The target the menu would send Paste to, found without pasting (the test does not
        // read the person's pasteboard).
        var responder = window.firstResponder
        while let current = responder, !current.responds(to: #selector(NSText.paste(_:))) {
            responder = current.nextResponder
        }
        #expect(responder is NSTextView, "the editor takes Paste")
        #expect(board.pastes == 0)
    }
}
}
#endif
