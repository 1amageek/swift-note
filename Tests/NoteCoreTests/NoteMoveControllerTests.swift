#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3m: the rules of the machine.
@Suite("App-driven moves")
struct AppMoveMachineTests {
    typealias Machine = InteractionMachine<String>
    private let frame = CGRect(x: 0, y: 0, width: 10, height: 10)

    private func moving(_ machine: inout Machine) -> [Machine.Effect] {
        machine.beginMove([("a", frame)], at: .zero, editing: nil, hierarchy: .init(roots: ["a"]), snap: nil, routes: [])
    }

    @Test("Only the app moves and ends it; the pointer does neither (AM-1)")
    func owner() {
        var machine = Machine()
        let began = moving(&machine)
        #expect(began == [.event(.began(.drag(["a"])))])
        machine.move(to: CGPoint(x: 50, y: 0), contents: { _ in [] })
        #expect(machine.overrides["a"] == frame)
        let released = machine.release(selection: [], isPresent: { _ in true })
        #expect(released.isEmpty && machine.isAppMove)
        let isMoved = machine.moveMove(to: CGPoint(x: 7, y: 3))
        #expect(isMoved)
        #expect(machine.overrides["a"] == frame.offsetBy(dx: 7, dy: 3))
        let second = moving(&machine)
        #expect(second.isEmpty, "one interaction at a time")
        let effects = machine.endMove { _, _ in .init(parent: "box") }
        #expect(effects?.first == .edit(.move(
            [NoteFrameChange(id: "a", before: frame, after: frame.offsetBy(dx: 7, dy: 3))], routes: [],
            parents: [NoteParentChange(id: "a", before: nil, after: "box")]
        )))
        let again = machine.endMove(dropTarget: nil)
        #expect(machine.mode == .idle && again == nil)
    }

    @Test("A move that did not move is reported too; a pointer's is not the app's (AM-2)")
    func unmoved() {
        var machine = Machine()
        _ = moving(&machine)
        let ended = machine.endMove(dropTarget: nil)
        #expect(ended?.count == 2)
        _ = machine.pressContent("a", additive: false, at: .zero, selection: [], editing: nil, framesInDataOrder: { _ in [("a", frame)] })
        let isMoved = machine.moveMove(to: CGPoint(x: 9, y: 9))
        let notEnded = machine.endMove(dropTarget: nil)
        #expect(!isMoved && notEnded == nil && !machine.isAppMove)
        let released = machine.release(selection: ["a"], isPresent: { _ in true })
        #expect(released == [.event(.ended(.drag(["a"]), committed: true))])
    }

    @Test("A content the app's data moves meanwhile leaves the move, as a pointer's (AM-3)")
    func appData() {
        var machine = Machine()
        _ = machine.beginMove([("a", frame), ("b", frame)], at: .zero, editing: nil, hierarchy: .init(roots: ["a", "b"]), snap: nil, routes: [])
        _ = machine.appDataChanged(frame: { $0 == "a" ? self.frame : nil })
        #expect(machine.isAppMove && Set(machine.overrides.keys) == ["a"])
        let cancelled = machine.appDataChanged(frame: { _ in nil })
        #expect(cancelled == [.event(.ended(.drag(["a"]), committed: false))])
    }
}

extension WindowHostedTests {
    /// Stage 3m on a real `Note`.
    @Suite("App-driven moves (integration)")
    @MainActor
    struct NoteMoveControllerTests {
        typealias Base = NoteInteractionIntegrationTests
        struct Item: Identifiable { let id: String; var frame: CGRect; var isBox = false }

        @MainActor @Observable
        final class Board {
            var document = 1
            var items: [Item]
            var selection: Set<String> = []
            @ObservationIgnored var edits: [NoteEdit<String>] = []
            @ObservationIgnored let moves = NoteMoveController<String>()
            init(_ items: [Item]) { self.items = items }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection) {
                    NoteContents(board.items, frame: \.frame) { item in (item.isBox ? Color.yellow : .black).frame(maxWidth: .infinity, maxHeight: .infinity) }
                        .container { $0.isBox }
                }
                .noteDocument(board.document)
                .noteMoveController(board.moves)
                .noteSelectionDecoration(nil)
                .onNoteEdit { board.edits.append($0) }
                .background(.white)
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

        @Test("A drag goes on in the next document: drawn at the pointer, dropped into the container there, one edit; the old one edits nothing (AM-1, AM-2, AM-4)", .timeLimit(.minutes(1)))
        func goesOn() throws {
            let board = Board([Item(id: "a", frame: CGRect(x: 20, y: 20, width: 40, height: 40))])
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.mouse(.leftMouseDown, CGPoint(x: 40, y: 40), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 100, y: 40), in: window)
            board.items = [
                Item(id: "box", frame: CGRect(x: 200, y: 100, width: 180, height: 180), isBox: true),
                Item(id: "a", frame: CGRect(x: 80, y: 20, width: 40, height: 40)),
            ]
            board.document = 2
            Base.settle(window)
            #expect(board.moves.begin(["a"], at: CGPoint(x: 100, y: 40)) && board.moves.isMoving)
            #expect(board.moves.move(to: CGPoint(x: 280, y: 180)))
            // The pointer's own events reach neither move.
            Base.mouse(.leftMouseDragged, CGPoint(x: 20, y: 250), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 20, y: 250), in: window)
            Base.settle(window)
            #expect(WindowHostedTests.inkBounds(of: window, in: CGRect(origin: .zero, size: Base.size)) == CGRect(x: 260, y: 160, width: 40, height: 40))
            #expect(board.edits.isEmpty && board.moves.isMoving)
            #expect(board.moves.end() && !board.moves.isMoving)
            #expect(board.edits == [.move(
                [NoteFrameChange(id: "a", before: CGRect(x: 80, y: 20, width: 40, height: 40), after: CGRect(x: 260, y: 160, width: 40, height: 40))],
                routes: [], parents: [NoteParentChange(id: "a", before: nil, after: "box")]
            )])
            #expect(board.selection == ["a"] && !board.moves.end())
        }

        @Test("While the pointer drags, the draft is what a release would report now, its drop into a container too; the release reports it; then there is none; it gives the pointer (MD-1, MD-3)", .timeLimit(.minutes(1)))
        func draft() throws {
            let box = CGRect(x: 200, y: 100, width: 180, height: 180)
            let start = CGRect(x: 20, y: 20, width: 40, height: 40)
            let board = Board([Item(id: "box", frame: box, isBox: true), Item(id: "a", frame: start)])
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.moves.draft == nil)
            Base.mouse(.leftMouseDown, CGPoint(x: 40, y: 40), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 70, y: 40), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 100, y: 40), in: window)
            let outside = try #require(board.moves.draft)
            #expect(outside.changes == [NoteFrameChange(id: "a", before: start, after: start.offsetBy(dx: 60, dy: 0))])
            #expect(outside.parents.isEmpty && !outside.isDrivenByApp)
            #expect(outside.pointer == CGPoint(x: 100, y: 40), "the pointer's world point (MD-3)")

            Base.mouse(.leftMouseDragged, CGPoint(x: 280, y: 180), in: window)
            let over = try #require(board.moves.draft)
            #expect(over.changes == [NoteFrameChange(id: "a", before: start, after: start.offsetBy(dx: 240, dy: 140))])
            #expect(over.parents == [NoteParentChange(id: "a", before: nil, after: "box")])
            #expect(over.pointer == CGPoint(x: 280, y: 180))
            #expect(board.edits.isEmpty)

            Base.mouse(.leftMouseUp, CGPoint(x: 280, y: 180), in: window)
            Base.settle(window)
            #expect(board.edits == [.move(over.changes, routes: [], parents: over.parents)], "the release reports the last draft")
            #expect(board.moves.draft == nil)
        }

        @Test("The app's move has a draft too, said to be the app's; a cancel ends it (MD-1)", .timeLimit(.minutes(1)))
        func appDraft() throws {
            let start = CGRect(x: 20, y: 20, width: 40, height: 40)
            let board = Board([Item(id: "a", frame: start)])
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.moves.begin(["a"], at: .zero) && board.moves.move(to: CGPoint(x: 5, y: 7)))
            let draft = try #require(board.moves.draft)
            #expect(draft.pointer == nil, "the app knows its own point (MD-3)")
            #expect(draft.isDrivenByApp && draft.changes == [NoteFrameChange(id: "a", before: start, after: start.offsetBy(dx: 5, dy: 7))])
            #expect(board.moves.cancel() && board.moves.draft == nil)
        }

        @Test("Nothing starts for a content that is not shown; a cancel and a document switch end it without an edit (AM-1, AM-3)", .timeLimit(.minutes(1)))
        func ends() throws {
            let board = Board([Item(id: "a", frame: CGRect(x: 20, y: 20, width: 40, height: 40))])
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(!board.moves.begin(["a", "gone"], at: .zero) && !board.moves.move(to: .zero) && !board.moves.cancel())
            #expect(board.moves.begin(["a"], at: .zero) && !board.moves.begin(["a"], at: .zero))
            #expect(board.moves.cancel() && !board.moves.isMoving)
            #expect(board.moves.begin(["a"], at: .zero) && board.moves.move(to: CGPoint(x: 9, y: 9)))
            board.document = 2
            Base.settle(window)
            #expect(!board.moves.isMoving && !board.moves.end() && board.edits.isEmpty)
        }
    }
}
#endif
