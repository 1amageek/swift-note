#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3q: a text box's lead paragraph in its own font, in the display, the fit and the
    /// editor, and an input method's composition left alone.
    @Suite("Note text lead (integration)")
    @MainActor
    struct NoteTextLeadTests {

        static let leadFont = NSFont.systemFont(ofSize: 24, weight: .bold)
        static let bodyFont = NSFont.systemFont(ofSize: 13)
        static let spacing: CGFloat = 6

        static func attributes() -> NoteTextAttributes {
            let style = NoteTextStyle(
                font: Font(bodyFont), color: nil, alignment: .leading, insets: EdgeInsets(), prompt: "", sizing: .fitHeight,
                lead: NoteTextLead(font: Font(leadFont), spacingAfter: spacing)
            )
            return NoteTextAttributes(style, fontContext: EnvironmentValues().fontResolutionContext, scheme: .light)
        }

        static func height(_ text: String, font: NSFont) -> CGFloat {
            NoteTextLayout(text: text, font: font, color: .black, width: 300).usedSize.height
        }

        @Test("TL-1: the lead paragraph in its font, followed by its spacing; the rest in the box's")
        func layout() throws {
            let attributes = Self.attributes()
            let text = attributes.attributedString("Title\nBody line")
            let leadFont = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            let leadBreak = try #require(text.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)
            let bodyFont = try #require(text.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
            #expect(leadFont.pointSize == 24 && leadBreak.pointSize == 24, "the lead with its line break")
            #expect(bodyFont.pointSize == 13)
            let both = NoteTextLayout(attributed: text, width: 300).usedSize.height
            let parts = Self.height("Title", font: Self.leadFont) + Self.spacing + Self.height("Body line", font: Self.bodyFont)
            #expect(abs(both - parts) <= 0.5, "lead \(Self.height("Title", font: Self.leadFont)) + \(Self.spacing) + body = \(parts), laid out \(both)")
            let leadOnly = NoteTextLayout(attributed: attributes.attributedString("Title"), width: 300).usedSize.height
            print("lead only: \(leadOnly), lead line \(Self.height("Title", font: Self.leadFont))")
            #expect(attributes.typing(at: 0, in: "" as NSString)[.font] as? NSFont == attributes.lead?[.font] as? NSFont, "an empty text starts the lead")
            #expect((attributes.typing(at: 5, in: "Title\n" as NSString)[.font] as? NSFont)?.pointSize == 24, "at the lead's end")
            #expect((attributes.typing(at: 6, in: "Title\n" as NSString)[.font] as? NSFont)?.pointSize == 13, "after its line break")
        }

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var text: String
        }

        @MainActor
        @Observable
        final class Board {
            var items = [Item(id: "t", frame: CGRect(x: 20, y: 20, width: 240, height: 40), text: "Title")]
            var editing: String?
            var text: Binding<String> {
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
                    NoteContents(board.items, frame: \.frame) { _ in
                        NoteTextBox(
                            text: board.text, font: Font(NoteTextLeadTests.bodyFont), sizing: .fitHeight,
                            lead: NoteTextLead(font: Font(NoteTextLeadTests.leadFont), spacingAfter: NoteTextLeadTests.spacing)
                        )
                    }
                    .editable { _ in true }
                }
                .onNoteEdit { board.apply($0) }
            }
        }

        static func editor(_ board: Board) -> (NSWindow, NSTextView)? {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            board.editing = "t"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { window.firstResponder is NSTextView }
            guard let editor = window.firstResponder as? NSTextView else {
                window.close()
                return nil
            }
            return (window, editor)
        }

        static func font(_ editor: NSTextView, at index: Int) -> CGFloat? {
            (editor.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize
        }

        @Test("TL-1, TL-2: Return after the lead starts the body in its font; deleting the break joins it to the lead; the box fits both")
        func typing() throws {
            let board = Board()
            let (window, editor) = try #require(Self.editor(board), "the edited text box did not take keyboard focus")
            defer { window.close() }
            editor.moveToEndOfDocument(nil)
            NoteTextLineBreakTests.key(36, "\r", in: window)
            for character in "Body" { NoteTextLineBreakTests.key(0, String(character), in: window) }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].text == "Title\nBody" }
            #expect(board.items[0].text == "Title\nBody")
            #expect(Self.font(editor, at: 0) == 24 && Self.font(editor, at: 6) == 13 && Self.font(editor, at: 9) == 13)
            let expected = Self.height("Title", font: Self.leadFont) + Self.spacing + Self.height("Body", font: Self.bodyFont)
            WindowHostedTests.waitUntil(timeout: 2, in: window) { abs(board.items[0].frame.height - expected) <= 0.5 }
            #expect(abs(board.items[0].frame.height - expected) <= 0.5, "fit \(board.items[0].frame.height), expected \(expected)")

            editor.setSelectedRange(NSRange(location: 6, length: 0))
            editor.deleteBackward(nil)
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].text == "TitleBody" }
            #expect(board.items[0].text == "TitleBody")
            #expect(Self.font(editor, at: 5) == 24, "the joined text is the lead's")
        }

        @Test("TL-3: while an input method composes nothing is set; the committed text takes the body's font")
        func composition() throws {
            let board = Board()
            board.items[0].text = "Title\n"
            let (window, editor) = try #require(Self.editor(board), "the edited text box did not take keyboard focus")
            defer { window.close() }
            editor.moveToEndOfDocument(nil)
            editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            WindowHostedTests.waitUntil(timeout: 0.5, in: window) { false }
            // Re-render the box while composing: the update and the change both restyle.
            board.items[0].frame.size.width = 250
            WindowHostedTests.waitUntil(timeout: 0.5, in: window) { false }
            #expect(editor.hasMarkedText(), "the composition goes on")
            #expect(editor.markedRange() == NSRange(location: 6, length: 1))
            editor.insertText("加", replacementRange: editor.markedRange())
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].text == "Title\n加" }
            #expect(!editor.hasMarkedText())
            #expect(board.items[0].text == "Title\n加")
            #expect(Self.font(editor, at: 6) == 13, "the committed text is the body's")
        }

        struct PromptView: View {
            @Bindable var board: Board
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { _ in
                        NoteTextBox(text: board.text, font: Font(NoteTextLeadTests.bodyFont), prompt: "Title")
                    }
                    .editable { _ in true }
                }
            }
        }

        static func promptShown(_ editor: NSTextView) -> Bool? {
            editor.subviews.first { $0 is NoteTextEditor.PromptView }.map { !$0.isHidden }
        }

        @Test("TL-6: an empty edited box shows its prompt until something is typed or composed")
        func prompt() throws {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let board = Board()
            board.items[0].text = ""
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PromptView(board: board))
            window.orderFrontRegardless()
            defer { window.close() }
            board.editing = "t"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { window.firstResponder is NSTextView }
            let editor = try #require(window.firstResponder as? NSTextView, "the edited text box did not take keyboard focus")
            WindowHostedTests.waitUntil(timeout: 1, in: window) { Self.promptShown(editor) == true }
            #expect(Self.promptShown(editor) == true, "the empty box shows its prompt while edited")

            NoteTextLineBreakTests.key(0, "a", in: window)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.items[0].text == "a" }
            #expect(Self.promptShown(editor) == false, "typing hides it")
            editor.deleteBackward(nil)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.items[0].text.isEmpty && Self.promptShown(editor) == true }
            #expect(Self.promptShown(editor) == true, "emptied, it shows again")

            editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(Self.promptShown(editor) == false, "a composition hides it")
            editor.unmarkText()
        }
    }
}
#endif
