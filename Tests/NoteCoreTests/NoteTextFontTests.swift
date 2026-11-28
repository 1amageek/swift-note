#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Text across fonts and sizes: display and live editor agree, the editor uses
    /// TextKit 2, fitting boxes match the editor's layout, and size changes refit.
    @Suite("Note text fonts (integration)")
    @MainActor
    struct NoteTextFontTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var text: String
            var font: Font
            var sizing: NoteTextSizing
        }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            var editing: String?
            init(font: Font, sizing: NoteTextSizing, frame: CGRect) {
                items = [Item(id: "t", frame: frame, text: "Agreeable gypsy line\nSecond quip, jog", font: font, sizing: sizing)]
            }
            func text(for id: String) -> Binding<String> {
                Binding(get: { self.items[0].text }, set: { self.items[0].text = $0 })
            }
            func apply(_ edit: NoteEdit<String>) {
                for change in edit.changes { items[0].frame = change.after }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        NoteTextBox(text: board.text(for: item.id), font: item.font, sizing: item.sizing)
                    }
                    .editable { _ in true }
                }
                .onNoteEdit { board.apply($0) }
                .background(Color.white)
            }
        }

        final class FirstMouseHostingView<V: View>: NSHostingView<V> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }

        nonisolated static let fonts: [(String, Font)] = [
            ("system 13", .system(size: 13)),
            ("system 24", .system(size: 24)),
            ("serif 18", .system(size: 18, design: .serif)),
            ("monospaced 15", .system(size: 15, design: .monospaced)),
            ("Helvetica Neue 20", .custom("Helvetica Neue", size: 20)),
            ("bold 16", .system(size: 16, weight: .bold)),
            ("title", .title),
            ("caption", .caption),
        ]

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            return window
        }

        static func editor(in window: NSWindow) -> NoteTextEditor.FocusingTextView? {
            window.firstResponder as? NoteTextEditor.FocusingTextView
        }

        static func startEditing(_ board: Board, in window: NSWindow) -> NoteTextEditor.FocusingTextView? {
            board.editing = "t"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { editor(in: window) != nil }
            guard let editor = editor(in: window) else { return nil }
            editor.insertionPointColor = .clear
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
            return editor
        }

        /// The height TextKit 2 uses for the editor's text.
        static func usedHeight(of editor: NSTextView) -> CGFloat? {
            guard let manager = editor.textLayoutManager else { return nil }
            manager.ensureLayout(for: manager.documentRange)
            return manager.usageBoundsForTextContainer.height
        }

        @Test("Display and editor draw the same glyphs at the same place; the editor uses TextKit 2",
              arguments: Self.fonts.indices)
        func displayMatchesEditor(fontIndex: Int) {
            let (name, font) = Self.fonts[fontIndex]
            let board = Board(font: font, sizing: .fixed, frame: CGRect(x: 20, y: 20, width: 420, height: 160))
            let window = Self.makeWindow(board)
            defer { window.close() }
            let box = CGRect(x: 15, y: 15, width: 430, height: 170)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { WindowHostedTests.inkBounds(of: window, in: box) != nil }
            let displayed = WindowHostedTests.inkBounds(of: window, in: box)
            guard let editor = Self.startEditing(board, in: window) else {
                Issue.record("\(name): the editor did not take keyboard focus")
                return
            }
            #expect(editor.textLayoutManager != nil, "\(name): the editor uses TextKit 2")
            let editing = WindowHostedTests.inkBounds(of: window, in: box)
            #expect(editor.textLayoutManager != nil, "\(name): still TextKit 2 after drawing")
            print("FontParity \(name): displayed=\(String(describing: displayed)) editing=\(String(describing: editing))")
            guard let displayed, let editing else {
                Issue.record("\(name): could not find the text in the window image")
                return
            }
            #expect(abs(displayed.minX - editing.minX) <= 0.5, "\(name) left")
            #expect(abs(displayed.minY - editing.minY) <= 0.5, "\(name) top")
            #expect(abs(displayed.maxX - editing.maxX) <= 0.5, "\(name) right")
            #expect(abs(displayed.maxY - editing.maxY) <= 0.5, "\(name) bottom: line spacing")
        }

        @Test("A fitHeight box gets the height TextKit 2 uses for its text", arguments: Self.fonts.indices)
        func fitMatchesEditorLayout(fontIndex: Int) {
            let (name, font) = Self.fonts[fontIndex]
            let board = Board(font: font, sizing: .fitHeight, frame: CGRect(x: 20, y: 20, width: 300, height: 10))
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.height > 10 }
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
            let fitted = board.items[0].frame.height
            guard let editor = Self.startEditing(board, in: window), let used = Self.usedHeight(of: editor) else {
                Issue.record("\(name): no TextKit 2 editor")
                return
            }
            print("FontFit \(name): fitted=\(fitted) textKitUsed=\(used)")
            #expect(abs(fitted - used) <= 0.5, "\(name): box height matches the editor layout")
        }

        @Test("Changing the font size refits a fitHeight box and keeps display and editor aligned")
        func sizeChangeRefits() {
            let board = Board(font: .system(size: 13), sizing: .fitHeight, frame: CGRect(x: 20, y: 20, width: 300, height: 10))
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.height > 10 }
            let small = board.items[0].frame.height
            board.items[0].font = .system(size: 26)
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.height > small * 1.6 }
            let large = board.items[0].frame.height
            print("FontResize small=\(small) large=\(large)")
            #expect(large > small * 1.6, "doubling the size roughly doubles the two-line height")
            guard let editor = Self.startEditing(board, in: window), let used = Self.usedHeight(of: editor) else {
                Issue.record("no TextKit 2 editor")
                return
            }
            #expect(abs(large - used) <= 1)
            #expect(abs((editor.font?.pointSize ?? 0) - 26) < 0.01, "the editor follows the new size")
        }
    }
}
#endif
