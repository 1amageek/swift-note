#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// The three text sizing modes through a real `Note`.
    @Suite("Note text sizing (integration)")
    @MainActor
    struct NoteTextSizingIntegrationTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var text: String
            var sizing: NoteTextSizing
        }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "fixed", frame: CGRect(x: 10, y: 10, width: 80, height: 20), text: "One two three four five six seven eight", sizing: .fixed),
                Item(id: "height", frame: CGRect(x: 120, y: 10, width: 80, height: 20), text: "One two three four five six seven eight", sizing: .fitHeight),
                Item(id: "size", frame: CGRect(x: 230, y: 10, width: 200, height: 80), text: "Short", sizing: .fitSize),
            ]
            var editing: String?
            var edits: [NoteEdit<String>] = []

            func text(for id: String) -> Binding<String> {
                Binding(
                    get: { self.items.first { $0.id == id }?.text ?? "" },
                    set: { value in
                        if let index = self.items.firstIndex(where: { $0.id == id }) { self.items[index].text = value }
                    }
                )
            }

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let index = items.firstIndex(where: { $0.id == change.id }) { items[index].frame = change.after }
                }
            }

            func frame(_ id: String) -> CGRect { items.first { $0.id == id }!.frame }
            func autoResizes(_ id: String) -> Int {
                edits.filter { if case .autoResize(let change) = $0 { change.id == id } else { false } }.count
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        NoteTextBox(text: board.text(for: item.id), font: .system(size: 13), sizing: item.sizing)
                    }
                    .editable { _ in true }
                }
                .onNoteEdit { board.apply($0) }
            }
        }

        final class FirstMouseHostingView<V: View>: NSHostingView<V> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            return window
        }

        @Test("Fixed keeps its frame; fitHeight grows taller at its width; fitSize takes one line", .timeLimit(.minutes(1)))
        func modes() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.autoResizes("height") > 0 && board.autoResizes("size") > 0 }
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }

            #expect(board.frame("fixed") == CGRect(x: 10, y: 10, width: 80, height: 20))
            #expect(board.autoResizes("fixed") == 0)

            let height = board.frame("height")
            #expect(height.origin == CGPoint(x: 120, y: 10) && height.width == 80)
            #expect(height.height > 40, "eight words wrap to several lines at 80 pt")

            let size = board.frame("size")
            #expect(size.origin == CGPoint(x: 230, y: 10))
            #expect(size.width < 60 && size.height < 30, "one short line")

            // Applied requests are not repeated.
            #expect(board.autoResizes("height") == 1)
            #expect(board.autoResizes("size") == 1)
        }

        @Test("Typing a new line into a fitHeight box grows it again", .timeLimit(.minutes(1)))
        func typingGrows() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.autoResizes("height") > 0 }
            let before = board.frame("height").height
            board.editing = "height"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { window.firstResponder is NSTextView }
            guard let editor = window.firstResponder as? NSTextView else {
                Issue.record("the edited text box did not take keyboard focus")
                return
            }
            editor.moveToEndOfDocument(nil)
            editor.insertText("\nnine ten eleven twelve", replacementRange: NSRange(location: NSNotFound, length: 0))
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.frame("height").height > before }
            #expect(board.frame("height").height > before)
            #expect(board.frame("height").width == 80)
        }
    }
}
#endif
