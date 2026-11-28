#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Line breaks typed with the Return key, in every sizing mode.
    @Suite("Note text line breaks (integration)")
    @MainActor
    struct NoteTextLineBreakTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var text: String
            var sizing: NoteTextSizing
        }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            var editing: String?
            init(sizing: NoteTextSizing) {
                items = [Item(id: "t", frame: CGRect(x: 20, y: 20, width: 160, height: 24), text: "First", sizing: sizing)]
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

        static func key(_ keyCode: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ) else { preconditionFailure("Could not create a key event") }
            window.sendEvent(event)
        }

        @Test("Return inserts a line break and keeps editing", arguments: [NoteTextSizing.fixed, .fitHeight, .fitSize])
        func returnKey(sizing: NoteTextSizing) {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let board = Board(sizing: sizing)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            defer { window.close() }
            board.editing = "t"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { window.firstResponder is NSTextView }
            guard let editor = window.firstResponder as? NSTextView else {
                Issue.record("the edited text box did not take keyboard focus")
                return
            }
            editor.moveToEndOfDocument(nil)
            Self.key(36, "\r", in: window)
            for character in "Second" {
                Self.key(0, String(character), in: window)
            }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].text.hasSuffix("Second") }
            #expect(board.items[0].text == "First\nSecond")
            #expect(board.editing == "t")
            switch sizing {
            case .fixed:
                #expect(board.items[0].frame.size == CGSize(width: 160, height: 24))
            case .fitHeight:
                WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.height > 28 }
                #expect(board.items[0].frame.width == 160)
                #expect(board.items[0].frame.height > 28, "two lines")
            case .fitSize:
                // "Second" is the wider line; the box follows it after the last keystroke.
                WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.width > 35 }
                #expect(board.items[0].frame.width > 35 && board.items[0].frame.width < 80)
                #expect(board.items[0].frame.height > 28, "two lines")
            }
        }

        /// Bounding box of dark pixels inside `rect` (top-left origin, points).
        static func inkBounds(of window: NSWindow, in rect: CGRect) -> CGRect? {
            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.brightnessComponent < 0.5 && color.alphaComponent > 0.5 {
                        minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                    }
                }
            }
            guard minX <= maxX else { return nil }
            return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                          width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        }

        @Test("Entering editing does not move the text")
        func editingKeepsTextPosition() {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let board = Board(sizing: .fixed)
            board.items[0].text = "Alignment"
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = FirstMouseHostingView(rootView: BoardView(board: board).background(Color.white))
            window.orderFrontRegardless()
            defer { window.close() }
            let box = CGRect(x: 10, y: 10, width: 180, height: 44)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { Self.inkBounds(of: window, in: box) != nil }
            let displayed = Self.inkBounds(of: window, in: box)
            board.editing = "t"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { window.firstResponder is NSTextView }
            // Hide the insertion point so only glyphs are compared.
            (window.firstResponder as? NSTextView)?.insertionPointColor = .clear
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
            let editing = Self.inkBounds(of: window, in: box)
            print("Alignment displayed=\(String(describing: displayed)) editing=\(String(describing: editing))")
            guard let displayed, let editing else {
                Issue.record("could not find the text in the window image")
                return
            }
            #expect(abs(displayed.minX - editing.minX) <= 1)
            #expect(abs(displayed.minY - editing.minY) <= 1)
        }
    }
}
#endif
