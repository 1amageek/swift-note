#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3b on a real `Note` with window events: lock, read-only, groups, snap.
    @Suite("Note editing rules (integration)")
    @MainActor
    struct NoteEditingIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var parent: String?
            var isLocked = false
            var isGroup = false
        }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            var selection: Set<String> = []
            var editing: String?
            var edits: [NoteEdit<String>] = []
            var configuration = NoteConfiguration()

            init(_ items: [Item]) { self.items = items }

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                switch edit {
                case .delete(let ids):
                    items.removeAll { ids.contains($0.id) }
                case .move(let changes, _, let parents):
                    for change in changes {
                        if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].frame = change.after }
                    }
                    for change in parents {
                        if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].parent = change.after }
                    }
                default:
                    for change in edit.changes {
                        if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].frame = change.after }
                    }
                }
            }

            func frame(_ id: String) -> CGRect? { items.first { $0.id == id }?.frame }
            func parent(_ id: String) -> String? { items.first { $0.id == id }?.parent }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection, editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        Color(white: item.isGroup ? 0.9 : 0.6)
                    }
                    .parent(\.parent)
                    .locked(\.isLocked)
                    .container(\.isGroup)
                    .editable { _ in true }
                }
                .noteConfiguration(board.configuration)
                .onNoteEdit { board.apply($0) }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            Base.settle(window)
            return window
        }

        static func click(_ point: CGPoint, in window: NSWindow) {
            Base.mouse(.leftMouseDown, point, in: window)
            Base.mouse(.leftMouseUp, point, in: window)
            Base.settle(window)
        }

        static func delete(in window: NSWindow) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}",
                isARepeat: false, keyCode: 51
            ) else { preconditionFailure("Could not create a key event") }
            NSApplication.shared.sendEvent(event)
            Base.settle(window)
        }

        @Test("A locked content is selected by a press but not moved, resized or deleted (L-2)", .timeLimit(.minutes(1)))
        func locked() {
            let board = Board([Item(id: "lock", frame: CGRect(x: 40, y: 40, width: 100, height: 80), isLocked: true)])
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.drag(from: CGPoint(x: 80, y: 80), to: CGPoint(x: 140, y: 120), in: window)
            #expect(board.selection == ["lock"])
            #expect(board.edits.isEmpty, "no move")
            // The bottom-right handle of the only selected content: not offered.
            Base.drag(from: CGPoint(x: 140, y: 120), to: CGPoint(x: 180, y: 160), in: window)
            #expect(board.edits.isEmpty, "no resize")
            Self.delete(in: window)
            #expect(board.edits.isEmpty && board.items.count == 1, "not deleted")
        }

        @Test("A press on a locked content moves nothing, not even the other selected contents (L-2)", .timeLimit(.minutes(1)))
        func lockedPressMovesNothing() {
            let board = Board([
                Item(id: "lock", frame: CGRect(x: 40, y: 40, width: 100, height: 80), isLocked: true),
                Item(id: "free", frame: CGRect(x: 220, y: 40, width: 100, height: 80)),
            ])
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.selection = ["lock", "free"]
            Base.settle(window)
            Base.drag(from: CGPoint(x: 80, y: 80), to: CGPoint(x: 120, y: 140), in: window)
            #expect(board.edits.isEmpty)
            // Pressing the free one moves it alone: the locked one stays.
            Base.drag(from: CGPoint(x: 260, y: 80), to: CGPoint(x: 260, y: 140), in: window)
            guard case .move(let moved, _, _) = board.edits.last else {
                Issue.record("expected a move")
                return
            }
            #expect(moved.map(\.id) == ["free"])
        }

        @Test("Read-only: presses select, nothing moves, resizes, deletes or edits (RO-1)", .timeLimit(.minutes(1)))
        func readOnly() {
            let board = Board([Item(id: "a", frame: CGRect(x: 40, y: 40, width: 100, height: 80))])
            board.configuration.isReadOnly = true
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.drag(from: CGPoint(x: 80, y: 80), to: CGPoint(x: 140, y: 120), in: window)
            #expect(board.selection == ["a"])
            Base.drag(from: CGPoint(x: 140, y: 120), to: CGPoint(x: 180, y: 160), in: window)
            Self.delete(in: window)
            #expect(board.edits.isEmpty)
            #expect(board.frame("a") == CGRect(x: 40, y: 40, width: 100, height: 80))
        }

        @Test("A container moves with its members; dragging a member out and a content in changes parents in the move edit (G-2, G-3)", .timeLimit(.minutes(1)))
        func groups() {
            let board = Board([
                Item(id: "g", frame: CGRect(x: 20, y: 20, width: 180, height: 160), isGroup: true),
                Item(id: "m", frame: CGRect(x: 40, y: 60, width: 40, height: 40), parent: "g"),
                Item(id: "free", frame: CGRect(x: 280, y: 60, width: 40, height: 40)),
            ])
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Drag the container by its empty area: its member moves with it.
            Base.drag(from: CGPoint(x: 150, y: 150), to: CGPoint(x: 160, y: 160), in: window)
            guard case .move(let moved, _, let reparented) = board.edits.last else {
                Issue.record("expected a move, got \(board.edits)")
                return
            }
            #expect(moved.map(\.id) == ["g", "m"])
            #expect(reparented.isEmpty)
            #expect(board.frame("m")?.origin == CGPoint(x: 50, y: 70))
            // Drag the member out of the container.
            Base.drag(from: CGPoint(x: 70, y: 90), to: CGPoint(x: 250, y: 250), in: window)
            guard case .move(let out, _, let left) = board.edits.last else {
                Issue.record("expected a second move")
                return
            }
            #expect(out.map(\.id) == ["m"])
            #expect(left == [NoteParentChange(id: "m", before: "g", after: nil)])
            #expect(board.parent("m") == nil)
            // Drag the free content into the container.
            Base.drag(from: CGPoint(x: 300, y: 80), to: CGPoint(x: 100, y: 100), in: window)
            guard case .move(_, _, let joined) = board.edits.last else {
                Issue.record("expected a third move")
                return
            }
            #expect(joined == [NoteParentChange(id: "free", before: nil, after: "g")])
            #expect(board.parent("free") == "g")
        }

        @Test("Deleting a container deletes its members; a locked member keeps the container (G-4, L-2)", .timeLimit(.minutes(1)))
        func deleteCascade() {
            let board = Board([
                Item(id: "g", frame: CGRect(x: 20, y: 20, width: 180, height: 160), isGroup: true),
                Item(id: "m", frame: CGRect(x: 40, y: 60, width: 40, height: 40), parent: "g"),
                Item(id: "h", frame: CGRect(x: 220, y: 20, width: 160, height: 160), isGroup: true),
                Item(id: "k", frame: CGRect(x: 240, y: 60, width: 40, height: 40), parent: "h", isLocked: true),
            ])
            let window = Self.makeWindow(board)
            defer { window.close() }
            // A click gives the surface keyboard focus; then both containers are selected.
            Self.click(CGPoint(x: 150, y: 150), in: window)
            board.selection = ["g", "h"]
            Base.settle(window)
            Self.delete(in: window)
            #expect(board.edits == [.delete(["g", "m"])])
            #expect(board.items.map(\.id) == ["h", "k"])
        }

        @Test("A snapped drag puts the pressed content's origin on the grid (SN-1)", .timeLimit(.minutes(1)))
        func snap() {
            let board = Board([Item(id: "a", frame: CGRect(x: 43, y: 41, width: 60, height: 40))])
            board.configuration.snapGrid = 20
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Origin (43, 41) moved by (33, 27) is (76, 68): the nearest grid point is (80, 60).
            Base.drag(from: CGPoint(x: 60, y: 60), to: CGPoint(x: 93, y: 87), in: window)
            #expect(board.frame("a")?.origin == CGPoint(x: 80, y: 60))
        }
    }
}
#endif
