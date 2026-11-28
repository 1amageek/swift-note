#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Two collections of different element and view types on one real `Note`
    /// (Stage 3a A-1..A-3).
    @Suite("Note declaration (integration)")
    @MainActor
    struct NoteDeclarationIntegrationTests {

        struct Card: Identifiable, Hashable { let id: String; var frame: CGRect }
        struct Sticker: Identifiable, Hashable { let id: String; var rect: CGRect }

        @MainActor
        @Observable
        final class Board {
            var cards = [Card(id: "card", frame: CGRect(x: 40, y: 40, width: 120, height: 80))]
            var stickers = [Sticker(id: "sticker", rect: CGRect(x: 120, y: 60, width: 80, height: 80))]
            var selection: Set<String> = []
            var edits: [NoteEdit<String>] = []

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let index = cards.firstIndex(where: { $0.id == change.id }) { cards[index].frame = change.after }
                    if let index = stickers.firstIndex(where: { $0.id == change.id }) { stickers[index].rect = change.after }
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection) {
                    NoteContents(board.cards, frame: \.frame) { _ in Color(red: 1, green: 0, blue: 0) }
                    NoteContents(board.stickers, frame: \.rect) { _ in Circle().fill(Color(red: 0, green: 0, blue: 1)) }
                }
                .onNoteEdit { board.apply($0) }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: NoteInteractionIntegrationTests.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NoteInteractionIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        @Test("Both collections are drawn, the later one over the earlier, and it wins the press; edits name either", .timeLimit(.minutes(1)))
        func twoCollections() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            let card = NoteExtensionPointTests.color(in: window, at: CGPoint(x: 60, y: 60))
            let overlap = NoteExtensionPointTests.color(in: window, at: CGPoint(x: 150, y: 100))
            #expect(card.r > 0.8 && card.b < 0.2, "the card's view: \(card)")
            #expect(overlap.b > 0.8 && overlap.r < 0.2, "the sticker is drawn over the card: \(overlap)")

            NoteInteractionIntegrationTests.drag(from: CGPoint(x: 150, y: 100), to: CGPoint(x: 170, y: 130), in: window)
            WindowHostedTests.waitUntil(in: window) { !board.edits.isEmpty }
            #expect(board.selection == ["sticker"], "the later collection wins the press where they overlap")
            guard case .move(let moved, _, _) = board.edits.last else {
                Issue.record("expected a move, got \(board.edits)")
                return
            }
            #expect(moved.map(\.id) == ["sticker"])
            #expect(board.stickers[0].rect.origin == CGPoint(x: 140, y: 90))

            NoteInteractionIntegrationTests.drag(from: CGPoint(x: 60, y: 60), to: CGPoint(x: 60, y: 90), in: window)
            WindowHostedTests.waitUntil(in: window) { board.edits.count == 2 }
            guard case .move(let movedCard, _, _) = board.edits.last else {
                Issue.record("expected a second move")
                return
            }
            #expect(movedCard.map(\.id) == ["card"])
            #expect(board.cards[0].frame.origin == CGPoint(x: 40, y: 70))
        }
    }
}
#endif
