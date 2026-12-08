#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Tables and text boxes in a real `Note`: fit, cell editing and keys.
    @Suite("Note table (integration)")
    @MainActor
    struct NoteTableIntegrationTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var table: NoteTableContent?
            var text: String = ""
        }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            var editing: String?
            var selection: Set<String> = []
            var edits: [NoteEdit<String>] = []
            var copied: [[String]] = []
            var duplicated: [[String]] = []
            init() {
                var table = NoteTableContent(rows: 3, columns: 3, columnWidth: 90, rowHeight: 26)
                table[0, 0] = "Name"; table[0, 1] = "Kind"; table[0, 2] = "Size"
                items = [
                    Item(id: "table", frame: CGRect(x: 20, y: 20, width: 10, height: 10), table: table),
                    Item(id: "text", frame: CGRect(x: 20, y: 200, width: 160, height: 30), table: nil, text: "Note"),
                ]
            }
            var table: NoteTableContent { items[0].table! }
            func tableBinding() -> Binding<NoteTableContent> {
                Binding(get: { self.items[0].table! }, set: { self.items[0].table = $0 })
            }
            func textBinding() -> Binding<String> {
                Binding(get: { self.items[1].text }, set: { self.items[1].text = $0 })
            }
            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let index = items.firstIndex(where: { $0.id == change.id }) { items[index].frame = change.after }
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection, editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        if item.table != nil {
                            NoteTable(content: board.tableBinding(), font: .system(size: 13))
                        } else {
                            NoteTextBox(text: board.textBinding(), font: .system(size: 13))
                        }
                    }
                    .editable { _ in true }
                    .resizeRule { $0.table != nil ? .fixed : NoteResizeRule() }
                }
                .onNoteEdit { board.apply($0) }
                .onNoteCopy(
                    canCopy: { _ in true },
                    copy: { board.copied.append($0); return true },
                    duplicate: { board.duplicated.append($0) }
                )
            }
        }

        final class FirstMouseHostingView<V: View>: NSHostingView<V> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }

        static let size = CGSize(width: 480, height: 320)

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            return window
        }

        static func doubleClick(_ point: CGPoint, in window: NSWindow) {
            for clickCount in 1...2 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1
                    ) else { preconditionFailure("Could not create a mouse event") }
                    NSApplication.shared.sendEvent(event)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                }
            }
        }

        static func key(_ keyCode: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ) else { preconditionFailure("Could not create a key event") }
            window.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        static func type(_ text: String, in window: NSWindow) {
            for character in text { key(0, String(character), in: window) }
        }

        @Test("The table's frame follows its grid", .timeLimit(.minutes(1)))
        func fitsGrid() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.width == 270 }
            #expect(board.items[0].frame == CGRect(x: 20, y: 20, width: 270, height: 78))
        }

        @Test("Double click edits the clicked cell; Tab, Return and Option-Return work; Escape stops the text, then the table (Stage 3o TT-6)", .timeLimit(.minutes(1)))
        func cellEditing() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.width == 270 }

            // Cell (1, 1): x 20 + 90..180, y 20 + 26..52.
            Self.doubleClick(CGPoint(x: 150, y: 60), in: window)
            WindowHostedTests.waitUntil(timeout: 2, in: window) {
                board.editing == "table" && window.firstResponder is NoteTextEditor.FocusingTextView
            }
            #expect(board.editing == "table")
            // While a cell's text is typed, Copy is the text view's and Duplicate reaches no
            // one: the note copies nothing (swift-note SPEC, Copy, C-1).
            let typing = window.firstResponder
            _ = typing?.tryToPerform(#selector(NSText.copy(_:)), with: nil)
            #expect(typing?.tryToPerform(Selector(("duplicate:")), with: nil) == false, "Duplicate passes the text view to no one")
            #expect(board.copied.isEmpty && board.duplicated.isEmpty)
            Self.type("Bob", in: window)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.table[1, 1] == "Bob" }
            #expect(board.table[1, 1] == "Bob", "the double-clicked cell is edited")

            // Each cell gets its own editor; wait for focus to reach the next one.
            let first = window.firstResponder
            Self.key(48, "\t", in: window)  // Tab -> (1, 2)
            WindowHostedTests.waitUntil(timeout: 1, in: window) {
                window.firstResponder is NoteTextEditor.FocusingTextView && window.firstResponder !== first
            }
            Self.type("3", in: window)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.table[1, 2] == "3" }
            #expect(board.table[1, 2] == "3")

            let second = window.firstResponder
            Self.key(36, "\r", in: window)  // Return -> (2, 2)
            WindowHostedTests.waitUntil(timeout: 1, in: window) {
                window.firstResponder is NoteTextEditor.FocusingTextView && window.firstResponder !== second
            }
            Self.type("x", in: window)
            Self.key(36, "\r", .option, in: window)  // Option-Return: line break in the cell
            Self.type("y", in: window)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.table[2, 2] == "x\ny" }
            #expect(board.table[2, 2] == "x\ny")
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.height > 78 }
            #expect(board.items[0].frame.height > 78, "the row grew to two lines and the table refit")

            Self.key(53, "\u{1b}", in: window)  // Escape: the cell's text is no longer edited
            WindowHostedTests.waitUntil(timeout: 1, in: window) { !(window.firstResponder is NoteTextEditor.FocusingTextView) }
            #expect(board.editing == "table" && !(window.firstResponder is NoteTextEditor.FocusingTextView))
            Self.type("z", in: window)
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
            #expect(board.table[2, 2] == "x\ny", "no text is edited after Escape")
            // The headers only, no cell typed in: Copy and Duplicate are the note's, on the
            // table card (C-1, 2026-12-08).
            let headers = window.firstResponder
            #expect(headers?.tryToPerform(#selector(NSText.copy(_:)), with: nil) == true)
            #expect(headers?.tryToPerform(Selector(("duplicate:")), with: nil) == true)
            #expect(board.copied == [["table"]] && board.duplicated == [["table"]], "\(board.copied) \(board.duplicated)")
            Self.key(53, "\u{1b}", in: window)  // Escape again: the table
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.editing == nil }
            #expect(board.editing == nil)
        }

        @Test("Escape ends editing of a text box", .timeLimit(.minutes(1)))
        func escapeEndsTextEditing() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.editing = "text"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { window.firstResponder is NoteTextEditor.FocusingTextView }
            Self.key(53, "\u{1b}", in: window)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.editing == nil }
            #expect(board.editing == nil)
            #expect(board.items[1].text == "Note")
        }
    }
}
#endif
