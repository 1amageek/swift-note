#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

/// P2 / P3 measurement through synthesized mouse events. Runs only with
/// `NOTE_BENCHMARK=1 swift test -c release --filter DragBenchmark`; numbers from a
/// debug build are not representative.
extension WindowHostedTests {
@Suite(
    "DragBenchmark",
    .enabled(if: ProcessInfo.processInfo.environment["NOTE_BENCHMARK"] == "1")
)
@MainActor
struct DragBenchmarkTests {

    struct Card: Identifiable, Hashable {
        let id: Int
        var frame: CGRect
    }

    @MainActor
    enum Counter {
        static var bodies = 0
    }

    struct CardView: View {
        let card: Card
        var body: some View {
            Counter.bodies += 1
            return Text("#\(card.id)").font(.caption2).frame(maxWidth: .infinity, maxHeight: .infinity).background(.gray.opacity(0.3))
        }
    }

    @MainActor
    @Observable
    final class Board {
        var cards: [Card]
        var selection: Set<Int> = []
        var edits = 0
        init(count: Int) {
            cards = (0..<count).map { Card(id: $0, frame: CGRect(x: CGFloat($0 % 200) * 40, y: CGFloat($0 / 200) * 30, width: 36, height: 26)) }
        }
        func apply(_ edit: NoteEdit<Int>) {
            edits += 1
            for change in edit.changes { cards[change.id].frame = change.after }
        }
    }

    struct BoardView: View {
        @Bindable var board: Board
        var body: some View {
            Note(selection: $board.selection) {
                NoteContents(board.cards, frame: \.frame) { CardView(card: $0) }
            }
            .onNoteEdit { board.apply($0) }
        }
    }

    final class FirstMouseHostingView<V: View>: NSHostingView<V> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    static let size = CGSize(width: 900, height: 700)

    static func send(_ type: NSEvent.EventType, _ point: CGPoint, to window: NSWindow) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { preconditionFailure("Could not create a mouse event") }
        // NSApplication.sendEvent sets `currentEvent`, whose modifiers the note reads.
        NSApplication.shared.sendEvent(event)
    }

    static func pass(_ window: NSWindow) -> Double {
        let start = CACurrentMediaTime()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (CACurrentMediaTime() - start) * 1_000
    }

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
    }

    @Test("Drag frames and commit at 1k / 5k / 20k contents", arguments: [1_000, 5_000, 20_000], [1, 40])
    func drag(count: Int, selected: Int) async throws {
        SurfaceHostingTesting.acceptsFirstMouse = true
        let board = Board(count: count)
        // Select a block of visible contents starting at the top-left.
        board.selection = Set((0..<selected).map { ($0 / 8) * 200 + $0 % 8 })
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: 120, y: 120), size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: BoardView(board: board))
        window.orderFrontRegardless()
        // Let admissions drain so the drag measures steady state. Awaiting releases the
        // main actor so the surface's admission pump (a `.task`) can run; a nested run
        // loop inside this main-actor test would block it.
        var quietPasses = 0
        while quietPasses < 30 {
            let before = Counter.bodies
            try await Task.sleep(for: .milliseconds(8))
            _ = Self.pass(window)
            quietPasses = Counter.bodies == before ? quietPasses + 1 : 0
        }
        defer { window.close() }

        let start = CGPoint(x: 18, y: 13)  // inside content 0
        Self.send(.leftMouseDown, start, to: window)
        _ = Self.pass(window)
        var frames: [Double] = []
        var bodiesPerFrame: [Int] = []
        for step in 1...60 {
            let before = Counter.bodies
            Self.send(.leftMouseDragged, CGPoint(x: start.x + CGFloat(step) * 3, y: start.y + CGFloat(step)), to: window)
            frames.append(Self.pass(window))
            bodiesPerFrame.append(Counter.bodies - before)
        }

        let bodiesBeforeCommit = Counter.bodies
        Self.send(.leftMouseUp, CGPoint(x: start.x + 180, y: start.y + 60), to: window)
        let commit = Self.pass(window)
        let commitBodies = Counter.bodies - bodiesBeforeCommit
        print(String(
            format: "DragBenchmark N=%d selected=%d: drag frame median %.2f p95 %.2f max %.2f ms, content bodies per frame max %d (first %d); commit %.2f ms, bodies %d, edits %d",
            count, selected, Self.percentile(frames, 0.5), Self.percentile(frames, 0.95), frames.max() ?? 0,
            bodiesPerFrame.dropFirst().max() ?? 0, bodiesPerFrame.first ?? 0, commit, commitBodies, board.edits
        ))
        #expect(board.edits == 1)
        #expect(bodiesPerFrame.dropFirst().allSatisfy { $0 == 0 })
    }

    struct TextItem: Identifiable, Hashable {
        let id: Int
        var frame: CGRect
        var text: String
    }

    @MainActor
    @Observable
    final class TextBoard {
        var items: [TextItem]
        var editing: Int?
        init(count: Int) {
            items = (0..<count).map { TextItem(id: $0, frame: CGRect(x: CGFloat($0 % 200) * 40, y: CGFloat($0 / 200) * 30, width: 36, height: 26), text: "#\($0)") }
        }
        func text(for id: Int) -> Binding<String> {
            Binding(get: { self.items[id].text }, set: { self.items[id].text = $0 })
        }
    }

    struct TextBoardView: View {
        @Bindable var board: TextBoard
        var body: some View {
            Note(editing: $board.editing) {
                NoteContents(board.items, frame: \.frame) { item in
                    // Counted so the drain below sees admissions of text contents.
                    let _ = Counter.bodies += 1
                    NoteTextBox(text: board.text(for: item.id), font: .caption2)
                }
                .editable { _ in true }
            }
        }
    }

    @Test("Typing into an edited text box at 1k / 5k / 20k contents", arguments: [1_000, 5_000, 20_000])
    func typing(count: Int) async throws {
        SurfaceHostingTesting.acceptsFirstMouse = true
        let board = TextBoard(count: count)
        board.editing = 0
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: 120, y: 120), size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: TextBoardView(board: board))
        window.orderFrontRegardless()
        defer { window.close() }
        // Wait until the editor has focus and admissions have drained, so keystrokes are
        // measured in steady state.
        var quiet = 0
        while quiet < 30 {
            let before = Counter.bodies
            try await Task.sleep(for: .milliseconds(8))
            _ = Self.pass(window)
            quiet = window.firstResponder is NSTextView && Counter.bodies == before ? quiet + 1 : 0
        }
        guard let editor = window.firstResponder as? NSTextView else {
            Issue.record("the edited text box did not take keyboard focus")
            return
        }
        var keystrokes: [Double] = []
        for character in "abcdefghijklmnopqrst" {
            let start = CACurrentMediaTime()
            editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            _ = Self.pass(window)
            keystrokes.append((CACurrentMediaTime() - start) * 1_000)
        }
        print(String(
            format: "TypingBenchmark N=%d: keystroke median %.2f p95 %.2f max %.2f ms; text \"%@\"",
            count, Self.percentile(keystrokes, 0.5), Self.percentile(keystrokes, 0.95), keystrokes.max() ?? 0, board.items[0].text
        ))
        #expect(board.items[0].text.hasSuffix("abcdefghijklmnopqrst"))
    }
}
}
#endif
