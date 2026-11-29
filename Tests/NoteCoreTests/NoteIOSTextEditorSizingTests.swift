#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import NoteCore

/// The iOS text editor takes the size its container gives it (a table cell, a text box),
/// so text longer than a line wraps inside it instead of widening the editor over its
/// neighbors, and a fitting text box grows with each line typed into it.
@Suite("Note iOS text editor sizing")
@MainActor
struct NoteIOSTextEditorSizingTests {

    static func textView(in view: UIView) -> UITextView? {
        if let textView = view as? UITextView { return textView }
        for subview in view.subviews {
            if let found = textView(in: subview) { return found }
        }
        return nil
    }

    @Test("A wrapping editor is as wide as its frame, whatever the text's length")
    func wrapsInsideItsFrame() throws {
        let style = NoteTextStyle(font: .body, color: nil, alignment: .leading, insets: EdgeInsets(), prompt: "", sizing: .fixed)
        let editor = NoteTextEditor(text: .constant("1,200円 税込 and a line longer than the cell"), style: style)
            .frame(width: 66, height: 80)
            .frame(width: 300, height: 200, alignment: .topLeading)
        let (window, root) = NoteIOSInputTests.host(editor)
        defer { window.isHidden = true }
        let textView = try #require(Self.textView(in: root))
        root.layoutIfNeeded()
        #expect(abs(textView.bounds.width - 66) < 0.5, "width \(textView.bounds.width)")
        #expect(textView.frame.minX >= -0.5, "not shifted left of its frame")
    }

    struct Item: Identifiable { let id: String; var frame: CGRect }

    @Test("`.autocorrectionDisabled()` turns off correction and spell checking; without it the defaults stay")
    func autocorrection() throws {
        let style = NoteTextStyle(font: .body, color: nil, alignment: .leading, insets: EdgeInsets(), prompt: "", sizing: .fixed)
        for disabled in [true, false] {
            let editor = NoteTextEditor(text: .constant("\\frac{a}{b}"), style: style)
                .autocorrectionDisabled(disabled)
                .frame(width: 200, height: 40)
            let (window, root) = NoteIOSInputTests.host(editor)
            defer { window.isHidden = true }
            let textView = try #require(Self.textView(in: root))
            #expect(textView.autocorrectionType == (disabled ? .no : .default), "disabled \(disabled)")
            #expect(textView.spellCheckingType == (disabled ? .no : .default), "disabled \(disabled)")
        }
    }

    @Observable
    final class Board {
        var frame = CGRect(x: 20, y: 20, width: 300, height: 24)
        var text = "Auth→Store は推定（未確認）"
        var editing: String? = "t"
    }

    struct BoardView: View {
        @Bindable var board: Board
        var body: some View {
            Note(editing: $board.editing) {
                NoteContents([Item(id: "t", frame: board.frame)], frame: \.frame) { _ in
                    NoteTextBox(text: $board.text, font: .system(size: 13), insets: EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6), sizing: .fitHeight)
                }
                .editable { _ in true }
            }
            .onNoteEdit { edit in
                if case .autoResize(let change) = edit { board.frame = change.after }
            }
        }
    }

    @Test("A text box edited in a note grows with each typed line and shows every line")
    func textBoxGrowsInNote() throws {
        let board = Board()
        let (window, root) = NoteIOSInputTests.host(BoardView(board: board))
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let textView = try #require(Self.textView(in: root))
        let font = UIFont.systemFont(ofSize: 13)
        for (step, addition) in [" は今後の調査で確認する予定です", "。", "さらに長い説明を足して三行目まで折り返す"].enumerated() {
            textView.insertText(addition)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            root.layoutIfNeeded()
            // The text's height at the box's width, as the display lays it out.
            let expected = NoteTextLayout(text: board.text, font: font, color: .label, width: 288).usedSize.height
            #expect(expected > font.lineHeight * 1.5, "step \(step): the text wraps")
            #expect(abs(board.frame.height - (expected + 8)) < 1, "step \(step): box \(board.frame.height) for text \(expected)")
            #expect(abs(textView.bounds.height - expected) < 1, "step \(step): editor \(textView.bounds.height) for text \(expected)")
            #expect(textView.contentOffset == .zero, "step \(step): offset \(textView.contentOffset)")
            let manager = try #require(textView.textLayoutManager)
            let viewport = try #require(manager.textViewportLayoutController.viewportRange)
            #expect(manager.offset(from: viewport.endLocation, to: manager.documentRange.endLocation) == 0, "step \(step): the last line is shown; viewport \(manager.offset(from: manager.documentRange.location, to: viewport.location))..<\(manager.offset(from: manager.documentRange.location, to: viewport.endLocation)) of \(manager.offset(from: manager.documentRange.location, to: manager.documentRange.endLocation)); bounds \(textView.bounds); container \(textView.textContainer.size)")
            // The editor's own layout (not the separate measurement): every line it laid
            // out lies inside its bounds, and together they fill them.
            var lastLineBottom: CGFloat = 0
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                lastLineBottom = max(lastLineBottom, fragment.layoutFragmentFrame.maxY)
                return true
            }
            #expect(lastLineBottom <= textView.bounds.height + 0.5, "step \(step): last line ends at \(lastLineBottom), editor \(textView.bounds.height)")
            #expect(abs(lastLineBottom - textView.bounds.height) < 1, "step \(step): the editor's lines \(lastLineBottom) fill it \(textView.bounds.height)")
        }
        // Idle: the container keeps its height, so layout does not run again and again.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        #expect(textView.textContainer.size.height == .greatestFiniteMagnitude)
        #expect(!textView.layer.needsLayout(), "no layout pending once idle")
        textView.layoutIfNeeded()
        #expect(!textView.layer.needsLayout(), "a layout pass does not schedule another")
    }

    @Observable
    final class FixedBoard {
        var text = "One line"
        var editing: String? = "t"
    }

    struct FixedBoardView: View {
        @Bindable var board: FixedBoard
        var body: some View {
            Note(editing: $board.editing) {
                NoteContents([Item(id: "t", frame: CGRect(x: 20, y: 20, width: 200, height: 24))], frame: \.frame) { _ in
                    NoteTextBox(text: $board.text, font: .system(size: 13), insets: EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6), sizing: .fixed)
                }
                .editable { _ in true }
            }
        }
    }

    @Test("A fixed text box typed past its bottom keeps its frame and shows its first lines, as the display does")
    func fixedBoxOverflow() throws {
        let board = FixedBoard()
        let (window, root) = NoteIOSInputTests.host(FixedBoardView(board: board))
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let textView = try #require(Self.textView(in: root))
        let height = textView.bounds.height
        textView.insertText(" and much more text that wraps onto a second and a third line")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        root.layoutIfNeeded()
        #expect(abs(textView.bounds.height - height) < 0.5, "the frame does not grow: \(textView.bounds.height)")
        #expect(textView.contentOffset == .zero, "no scroll to the caret: \(textView.contentOffset)")
        #expect(!textView.isScrollEnabled)
        #expect(!textView.layer.needsLayout(), "no layout pending once idle")
    }
}
#endif
