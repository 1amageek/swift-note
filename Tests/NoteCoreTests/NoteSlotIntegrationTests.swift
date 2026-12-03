#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3k on a real `Note` with window events: contents held by a table's cells.
    @Suite("Slots (integration)")
    @MainActor
    struct NoteSlotIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable { let id: String; var frame: CGRect; var parent: String? }

        @MainActor
        @Observable
        final class Board {
            var table: NoteTableContent
            var items: [Item]
            var selection: Set<String> = []
            var editing: String?
            var accepts = true
            var fills = true
            var applies = true
            var configuration = NoteConfiguration()
            @ObservationIgnored var edits: [NoteEdit<String>] = []
            @ObservationIgnored var dropSlot: CGRect?

            init(held: Bool) {
                var table = NoteTableContent(rows: 3, columns: 2, columnWidth: 100, rowHeight: 28)
                table[0, 0] = "Cut"; table[0, 1] = "Text"
                if held { table.hold("pic", at: NoteTableCell(row: 1, column: 0), aspectRatio: 2) }
                self.table = table
                items = [
                    Item(id: "table", frame: CGRect(x: 20, y: 20, width: 200, height: 84)),
                    Item(id: "pic", frame: CGRect(x: 300, y: 200, width: 60, height: 60), parent: held ? "table" : nil),
                ]
            }

            func index(_ id: String) -> Int? { items.firstIndex { $0.id == id } }
            func frame(_ id: String) -> CGRect? { index(id).map { items[$0].frame } }

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                if case .fitSlots = edit, !applies { return }
                for change in edit.changes {
                    if let i = index(change.id) { items[i].frame = change.after }
                }
                if case .move(_, _, let parents) = edit {
                    for change in parents {
                        table.release(change.id)
                        if let cell = change.slot.flatMap(NoteTable.cell(ofSlot:)) {
                            table.hold(change.id, at: cell, aspectRatio: 2)
                        }
                        if let i = index(change.id) { items[i].parent = change.after }
                    }
                }
            }
            var slotEdits: [[NoteFrameChange<String>]] { edits.compactMap { if case .fitSlots(let c) = $0 { c } else { nil } } }
        }

        struct BoardView: View {
            @Bindable var board: Board
            private func name(_ item: Item) -> String? { item.parent == nil ? nil : item.id }

            private var contents: some NoteContent<String> {
                let fills = board.fills
                return NoteContents(board.items, frame: \.frame) { item in
                    ItemView(board: board, isTable: item.id == "table")
                }
                .parent(\.parent)
                .heldAs(name)
                .fillsSlots { (item: Item) -> Bool in fills && item.id == "pic" }
                .editable { (item: Item) -> Bool in item.id == "table" }
                .resizeRule { _ in .fixed }
            }

            var body: some View {
                Note(selection: $board.selection, editing: $board.editing) { contents }
                    .noteConfiguration(board.configuration)
                    .noteSelectionDecoration { [board] _, selection in
                        let slot = selection.dropSlot
                        MainActor.assumeIsolated { board.dropSlot = slot }
                    }
                    .onNoteEdit { board.apply($0) }
                    .background(Color.white)
            }
        }

        struct ItemView: View {
            @Bindable var board: Board
            let isTable: Bool
            var body: some View {
                if isTable {
                    NoteTable(content: $board.table, font: .system(size: 13), style: NoteTableStyle(background: .white), acceptsContents: board.accepts)
                } else {
                    Color(red: 1, green: 0, blue: 0)
                }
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

        static func red(in window: NSWindow, _ rect: CGRect) -> Int {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            var count = 0
            for y in Int(rect.minY)..<Int(rect.maxY) {
                for x in Int(rect.minX)..<Int(rect.maxX) {
                    guard let c = rep.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.usingColorSpace(.deviceRGB) else { continue }
                    if c.redComponent > 0.8, c.greenComponent < 0.4, c.blueComponent < 0.4 { count += 1 }
                }
            }
            return count
        }

        /// The held cell: column 0 is 100 wide, the picture 50 high.
        static let cellFrame = CGRect(x: 20, y: 48, width: 100, height: 50)

        @Test("A held content takes its cell's frame and follows it when text above grows the table or the app moves it (S-2, S-3)", .timeLimit(.minutes(1)))
        func follows() {
            let board = Board(held: true)
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(in: window) { board.frame("pic") == Self.cellFrame }
            #expect(board.frame("pic") == Self.cellFrame)
            #expect(board.frame("table") == CGRect(x: 20, y: 20, width: 200, height: 106))
            let settled = board.slotEdits.count
            Base.settle(window)
            #expect(board.slotEdits.count == settled, "nothing is reported at rest")

            board.table[0, 1] = "several words that take more than one line of this narrow column"
            WindowHostedTests.waitUntil(in: window) { (board.frame("pic")?.minY ?? 0) > Self.cellFrame.minY + 10 }
            let grown = board.frame("pic")
            #expect((grown?.minY ?? 0) > Self.cellFrame.minY + 10 && grown?.size == Self.cellFrame.size)

            board.items[0].frame.origin = CGPoint(x: 70, y: 40)
            WindowHostedTests.waitUntil(in: window) { board.frame("pic")?.minX == 70 }
            #expect(board.frame("pic")?.minX == 70)

            board.table.columnWidths[0] = 200
            WindowHostedTests.waitUntil(in: window) { board.frame("pic")?.size == CGSize(width: 200, height: 100) }
            #expect(board.frame("pic")?.size == CGSize(width: 200, height: 100))
        }

        @Test("When the app changes the table and its frame together, no content is ever sent to a place of the old layout, and all end in their cells (S-2, S-3)", .timeLimit(.minutes(1)))
        func changedTogether() {
            let board = Board(held: true)
            board.items.append(Item(id: "second", frame: CGRect(x: 500, y: 200, width: 60, height: 60), parent: nil))
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(in: window) { board.frame("pic") == Self.cellFrame }
            for round in 0..<6 {
                let before = board.edits.count
                // The second content goes in (or out): the table, its frame and the frames of
                // what it holds change in one step, as an app does that knows the geometry.
                if round.isMultiple(of: 2) {
                    board.table.hold("second", at: NoteTableCell(row: 2, column: 0), aspectRatio: 0.5)
                    board.items[2].parent = "table"
                } else {
                    board.table.release("second")
                    board.items[2].parent = nil
                }
                let geometry = board.table.geometry(font: .system(size: 13), style: NoteTableStyle(background: .white))
                board.items[0].frame.size = geometry.size
                func place(_ index: Int) {
                    guard let cell = board.table.cell(holding: board.items[index].id) else { return }
                    board.items[index].frame = geometry.contentRect(cell).offsetBy(dx: 20, dy: 20)
                }
                place(1)
                place(2)
                let wanted = board.items.map(\.frame)
                Base.settle(window)
                WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
                #expect(board.items.map(\.frame) == wanted, "round \(round)")
                #expect(board.edits.count == before, "round \(round): \(board.edits.dropFirst(before))")
            }
        }

        @Test("An app that declines is asked once; a read-only note asks nothing (S-3, RO-1)", .timeLimit(.minutes(1)))
        func declined() {
            let board = Board(held: true)
            board.applies = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(in: window) { !board.slotEdits.isEmpty }
            let asked = board.slotEdits.count
            board.items.append(Item(id: "other", frame: CGRect(x: 400, y: 300, width: 20, height: 20)))
            Base.settle(window)
            board.items[2].frame.origin.x = 380
            Base.settle(window)
            #expect(board.slotEdits.count == asked, "other data changes do not repeat the report")

            let readOnly = Board(held: true)
            readOnly.configuration.isReadOnly = true
            let second = Self.makeWindow(readOnly)
            defer { second.close() }
            Base.settle(second)
            #expect(readOnly.edits.isEmpty)
        }

        @Test("Dragging a content onto a vacant cell puts it in; dragging it out takes it out; a cell with text or a name takes none (S-4)", .timeLimit(.minutes(1)))
        func dropInAndOut() {
            let board = Board(held: false)
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Onto a text cell: an ordinary move.
            Base.drag(from: CGPoint(x: 330, y: 230), to: CGPoint(x: 70, y: 34), in: window)
            #expect(board.items[1].parent == nil && board.table.held.isEmpty)
            // Onto the vacant cell (1, 0).
            Base.drag(from: CGPoint(x: 70, y: 34), to: CGPoint(x: 70, y: 62), in: window)
            WindowHostedTests.waitUntil(in: window) { board.frame("pic") == Self.cellFrame }
            #expect(board.table.cell(holding: "pic") == NoteTableCell(row: 1, column: 0))
            #expect(board.items[1].parent == "table" && board.frame("pic") == Self.cellFrame)
            // Within its own cell: it stays.
            Base.drag(from: CGPoint(x: 70, y: 74), to: CGPoint(x: 80, y: 80), in: window)
            WindowHostedTests.waitUntil(in: window) { board.frame("pic") == Self.cellFrame }
            #expect(board.items[1].parent == "table" && board.frame("pic") == Self.cellFrame)
            // To the next cell of the same table.
            Base.drag(from: CGPoint(x: 70, y: 74), to: CGPoint(x: 170, y: 74), in: window)
            WindowHostedTests.waitUntil(in: window) { board.frame("pic")?.minX == 120 }
            #expect(board.table.cell(holding: "pic") == NoteTableCell(row: 1, column: 1) && board.items[1].parent == "table")
            // Out.
            Base.drag(from: CGPoint(x: 170, y: 74), to: CGPoint(x: 350, y: 250), in: window)
            #expect(board.items[1].parent == nil && board.table.held.isEmpty)
            // Not declared as filling slots: an ordinary move.
            board.fills = false
            Base.settle(window)
            Base.drag(from: CGPoint(x: 350, y: 250), to: CGPoint(x: 70, y: 62), in: window)
            #expect(board.items[1].parent == nil && board.table.held.isEmpty)
        }

        @Test("The slot a drag would end in is told to the decoration (S-5)", .timeLimit(.minutes(1)))
        func dropSlot() {
            let board = Board(held: false)
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.mouse(.leftMouseDown, CGPoint(x: 330, y: 230), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 100, y: 100), in: window)
            Base.mouse(.leftMouseDragged, CGPoint(x: 70, y: 62), in: window)
            Base.settle(window)
            #expect(board.dropSlot == CGRect(x: 20, y: 48, width: 100, height: 28))
            Base.mouse(.leftMouseUp, CGPoint(x: 70, y: 62), in: window)
            Base.settle(window)
            #expect(board.dropSlot == nil)
        }

        @Test("The table carries what it holds, and a press on it finds the held content (S-6)", .timeLimit(.minutes(1)))
        func carries() {
            let board = Board(held: true)
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(in: window) { board.frame("pic") == Self.cellFrame }
            Base.drag(from: CGPoint(x: 170, y: 74), to: CGPoint(x: 200, y: 124), in: window)
            #expect(board.frame("pic") == Self.cellFrame.offsetBy(dx: 30, dy: 50))
            #expect(board.table.cell(holding: "pic") != nil)
            Base.mouse(.leftMouseDown, CGPoint(x: 100, y: 124), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 100, y: 124), in: window)
            Base.settle(window)
            #expect(board.selection == ["pic"])
        }

        @Test("While the table is edited, what it holds is still seen (TS-8)", .timeLimit(.minutes(1)))
        func visibleWhileEdited() {
            let board = Board(held: true)
            let window = Self.makeWindow(board)
            defer { window.close() }
            WindowHostedTests.waitUntil(in: window) { board.frame("pic") == Self.cellFrame }
            Base.settle(window)
            let before = Self.red(in: window, Self.cellFrame)
            #expect(before > 3000)
            board.editing = "table"
            Base.settle(window)
            #expect(Self.red(in: window, Self.cellFrame) > before * 9 / 10)
            board.editing = nil
            Base.settle(window)
            #expect(Self.red(in: window, Self.cellFrame) > before * 9 / 10)
        }
    }
}
#endif
