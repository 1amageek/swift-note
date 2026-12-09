#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3i UI-6..UI-9: a table whose editing UI, keys and focus are the app's.
    @Suite("Table UI (integration)")
    @MainActor
    struct NoteTableUIIntegrationTests {
        typealias Base = NoteTableIntegrationTests

        @MainActor
        @Observable
        final class Board {
            var table: NoteTableContent = {
                var table = NoteTableContent(rows: 3, columns: 3, columnWidth: 90, rowHeight: 26)
                table[0, 0] = "Name"; table[0, 1] = "Kind"; table[0, 2] = "Size"
                return table
            }()
            var frame = CGRect(x: 20, y: 20, width: 10, height: 10)
            var editing: String?
            var selection: Set<String> = []
            var focus: NoteTableCell?
            var custom = true
            var drawsSelection = true
            var editsOnTap = false
            var viewport = Viewport()
            @ObservationIgnored var context: NoteTableEditingContext?
        }

        struct Item: Identifiable { let id: String; var frame: CGRect }

        /// The app's editing UI: the active cell is filled yellow (no ring), a single click
        /// does nothing, a double click edits the clicked cell's text.
        struct YellowFocus: View {
            let context: NoteTableEditingContext
            let board: Board
            var body: some View {
                let _ = { board.context = context }()
                let cell = context.cellRect(context.focused)
                let text = context.textRect(context.focused)
                ZStack(alignment: .topLeading) {
                    context.table
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture(count: 2).onEnded { context.editText(context.cell(at: $0.location)) })
                    Color(red: 1, green: 1, blue: 0)
                        .frame(width: cell.width, height: cell.height)
                        .offset(x: cell.minX, y: cell.minY)
                        .allowsHitTesting(false)
                    context.editor
                        .frame(width: text.width, height: text.height)
                        .offset(x: text.minX, y: text.minY)
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection, editing: $board.editing, viewport: $board.viewport) {
                    NoteContents([Item(id: "table", frame: board.frame)], frame: \.frame) { _ in
                        if board.custom {
                            NoteTable(
                                content: $board.table, font: .system(size: 13), focus: $board.focus,
                                // Return focuses the next column; Escape is the default's.
                                commands: { command, context in
                                    guard command == .newline else { return NoteTable.standardCommands(command, context) }
                                    context.focus(NoteTableCell(row: context.focused.row, column: context.focused.column + 1))
                                    return true
                                }
                            ) { context in YellowFocus(context: context, board: board) }
                        } else {
                            NoteTable(content: $board.table, font: .system(size: 13)) { context in
                                let _ = { board.context = context }()
                                NoteStandardTableEditing(context, ringColor: NoteTableStyle.standard.activeCellColor)
                            }
                        }
                    }
                    .editable { _ in true }
                    .editsOnTap { _ in board.editsOnTap }
                    .resizeRule { _ in .fixed }
                }
                .noteSelectionDecoration(board.drawsSelection ? { context, selection in
                    NoteSelectionDecoration.drawStandard(in: &context, selection)
                } : nil)
                .noteAffordances { _ in EmptyView() }
                .onNoteEdit { edit in
                    for change in edit.changes where change.id == "table" { board.frame = change.after }
                }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.frame.width == 270 }
            return window
        }

        /// One click in this window's top-left coordinates; `count` is the system's click count
        /// the events carry (2 for the second click of a double click).
        static func click(_ point: CGPoint, count: Int = 1, in window: NSWindow) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.x, y: Base.size.height - point.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: count, pressure: 1
                ) else { preconditionFailure("Could not create a mouse event") }
                NSApplication.shared.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }

        static func yellow(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { c.r > 0.8 && c.g > 0.8 && c.b < 0.5 }

        @Test("The app's UI shows the focus its way; its gestures and keys choose the cell; the focus binding is read and set (UI-7, UI-8)", .timeLimit(.minutes(1)))
        func customUI() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Cell (1, 1): x 110...200, y 46...72. Editing starts there.
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.focus == NoteTableCell(row: 1, column: 1) }
            #expect(board.editing == "table" && board.focus == NoteTableCell(row: 1, column: 1))
            #expect(Self.yellow(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 195, y: 68))), "the app's focus fill")
            Base.type("Bob", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[1, 1] == "Bob" }
            #expect(board.table[1, 1] == "Bob")
            // The app's Return: the next column.
            Base.key(36, "\r", in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.focus == NoteTableCell(row: 1, column: 2) }
            #expect(board.focus == NoteTableCell(row: 1, column: 2))
            // A single click on (2, 0) does nothing in this UI; a double click focuses it.
            Base.doubleClick(CGPoint(x: 60, y: 85), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.focus == NoteTableCell(row: 2, column: 0) }
            #expect(board.focus == NoteTableCell(row: 2, column: 0))
            // The app sets the focus.
            board.focus = NoteTableCell(row: 0, column: 2)
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            #expect(Self.yellow(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 285, y: 42))), "the app moved the focus")
            // Column and row sizes are clamped to their minimums.
            board.context?.setColumnWidth(0, to: 5)
            #expect(board.table.columnWidths[0] == NoteTableEditingContext.minimumColumnWidth)
            // Escape, the default's: the text, then the table (TT-6).
            Base.key(53, "\u{1b}", in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.isEditingText == false }
            #expect(board.editing == "table" && board.context?.isEditingText == false)
            Base.key(53, "\u{1b}", in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.editing == nil }
            #expect(board.editing == nil)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.focus == nil }
            #expect(board.focus == nil, "the focus binding is cleared when editing ends")
        }

        @Test("Editing starts at the app's focus when it set one (UI-8)", .timeLimit(.minutes(1)))
        func appFocusFirst() async {
            let board = Board()
            board.focus = NoteTableCell(row: 2, column: 2)
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            Base.type("Z", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[2, 2] == "Z" }
            #expect(board.table[2, 2] == "Z" && board.table[1, 1].isEmpty)
        }

        @Test("Custom UI selects cells, rows and columns across merges", .timeLimit(.minutes(1)))
        func customSelection() throws {
            let board = Board()
            let vertical = NoteTableCellRange(NoteTableCell(row: 1, column: 1), NoteTableCell(row: 2, column: 1))
            let horizontal = NoteTableCellRange(NoteTableCell(row: 0, column: 0), NoteTableCell(row: 0, column: 1))
            let mergedVertically = board.table.merge(vertical)
            let mergedHorizontally = board.table.merge(horizontal)
            #expect(mergedVertically && mergedHorizontally)
            let holding = NoteTableCell(row: 2, column: 2)
            board.table.hold("photo", at: holding, aspectRatio: 2)
            let original = board.table
            board.focus = NoteTableCell(row: 1, column: 1)
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.editing = "table"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.context != nil }

            let initial = try #require(board.context)
            initial.selectRow(Int.max)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.selectionKind == .row(2) }
            let rows = NoteTableCellRange(NoteTableCell(row: 1, column: 0), NoteTableCell(row: 2, column: 2))
            #expect(board.context?.selectionKind == .row(2))
            #expect(board.context?.selection == rows, "the row extends across the vertical merge")

            let rowSelection = try #require(board.context)
            rowSelection.selectColumn(1)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.selectionKind == .column(1) }
            let columns = NoteTableCellRange(NoteTableCell(row: 0, column: 0), NoteTableCell(row: 2, column: 1))
            #expect(board.context?.selectionKind == .column(1))
            #expect(board.context?.selection == columns, "the column extends across the horizontal merge")
            #expect(board.context?.canMergeSelection == false, "the selection spans the header and body")

            let columnSelection = try #require(board.context)
            columnSelection.selectCell(NoteTableCell(row: 2, column: 1))
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.selectionKind == .cell }
            #expect(board.context?.selection == vertical)
            #expect(board.focus == vertical.anchor)

            let cellSelection = try #require(board.context)
            cellSelection.selectCell(holding)
            let single = NoteTableCellRange(holding, holding)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.selection == single }
            #expect(board.context?.selection == single)
            #expect(board.focus == vertical.anchor, "selecting a holding cell preserves text focus")
            #expect(board.context?.canUnmerge == false, "the focused merge is outside the selection")
            #expect(board.table == original)
        }

        @Test("The app moving the focus through its binding collapses a row or column selection to the focused cell (TE-3)", .timeLimit(.minutes(1)))
        func appFocusCollapsesSelection() throws {
            let board = Board()
            board.focus = NoteTableCell(row: 0, column: 0)
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.editing = "table"
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.context != nil }

            try #require(board.context).selectRow(1)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.selectionKind == .row(1) }
            #expect(board.context?.selectionKind == .row(1))

            // The app moves the focus itself: the row is no longer what the person selected.
            let elsewhere = NoteTableCell(row: 2, column: 2)
            board.focus = elsewhere
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.focused == elsewhere }
            #expect(board.context?.focused == elsewhere)
            #expect(board.context?.selectionKind == .cell, "a stale row selection is not kept")
            #expect(board.context?.selection == NoteTableCellRange(elsewhere, elsewhere))

            try #require(board.context).selectColumn(0)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.context?.selectionKind == .column(0) }
            #expect(board.context?.selectionKind == .column(0), "selecting again after the move works")
        }

        @Test("The standard UI: a click selects the clicked cell and edits no text; a double click on it edits its text (Stage 3o TT-7)", .timeLimit(.minutes(1)))
        func standardClickSelects() async {
            let board = Board()
            board.custom = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            #expect(board.context?.isEditingText == true, "the double click that started editing edits the text")
            // One click on cell (2, 0): x 20...110, y 72...98.
            Self.click(CGPoint(x: 60, y: 85), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.isEditingText == false }
            let clicked = NoteTableCell(row: 2, column: 0)
            #expect(board.context?.selectionKind == .cell)
            #expect(board.context?.selection == NoteTableCellRange(clicked, clicked))
            #expect(board.context?.focused == clicked && board.context?.isEditingText == false)
            #expect(!(window.firstResponder is NoteTextEditor.FocusingTextView), "no text view has the keyboard")
            Base.type("Q", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            #expect(board.table[2, 0].isEmpty && board.table[1, 1].isEmpty, "typing after a click changes no cell")
            // A double click on the same cell edits its text.
            Self.click(CGPoint(x: 60, y: 85), count: 2, in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { window.firstResponder is NoteTextEditor.FocusingTextView }
            Base.type("Q", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[2, 0] == "Q" }
            #expect(board.table[2, 0] == "Q")
        }

        @Test("The standard UI adds and removes rows and columns, selects whole rows and columns without editing text, its corner selects the table on a click and moves it on a drag", .timeLimit(.minutes(1)))
        func standardStructure() async {
            let board = Board()
            board.custom = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            // The table is at (20, 20), 270 x 78, at zoom 1; every control is 28 points thick, 6
            // from the table (TP-4): the column bar at y -14...14, the row bar at x -14...14.
            // The column buttons are on the column bar's line: − x 296...324, + x 324...352.
            Self.click(CGPoint(x: 338, y: 5), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.columnCount == 4 }
            #expect(board.table.columnCount == 4, "+ added a column")
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.frame.width == 360 }
            #expect(board.frame.width == 360, "the table refit")
            // The row buttons are in the row bar's column, x -14...14: − at y 104...132.
            Self.click(CGPoint(x: 5, y: 118), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.rowCount == 2 }
            #expect(board.table.rowCount == 2, "− removed the last row")
            #expect(board.editing == "table", "the buttons keep editing")
            // Column C's header (x 200...290) selects C and makes its cell in row 1 the active
            // one; no text is edited (TT-4): typing changes no cell.
            Self.click(CGPoint(x: 245, y: 5), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .column(2) }
            #expect(board.context?.selectionKind == .column(2))
            #expect(board.context?.selection == NoteTableCellRange(NoteTableCell(row: 0, column: 2), NoteTableCell(row: 1, column: 2)))
            #expect(board.context?.focused == NoteTableCell(row: 1, column: 2) && board.context?.isEditingText == false)
            #expect(!(window.firstResponder is NoteTextEditor.FocusingTextView))
            let beforeTyping = board.table
            Base.type("C", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            #expect(board.table == beforeTyping, "typing with a column selected changes no cell")
            Self.click(CGPoint(x: 5, y: 33), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .row(0) }
            #expect(board.context?.selectionKind == .row(0))
            #expect(board.context?.selection == NoteTableCellRange(NoteTableCell(row: 0, column: 0), NoteTableCell(row: 0, column: 3)))
            Self.click(CGPoint(x: 65, y: 59), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .cell }
            let clicked = NoteTableCell(row: 1, column: 0)
            #expect(board.context?.selectionKind == .cell)
            #expect(board.context?.selection == NoteTableCellRange(clicked, clicked))
            #expect(NoteTableEditingContext.cellName(NoteTableCell(row: 1, column: 2)) == "C2")
            #expect(NoteTableEditingContext.columnName(26) == "AA")
            // A click on the corner (x -14...14, y -14...14) selects the whole table and keeps
            // the active cell; no text is edited, the table stays edited (TP-3, TP-5).
            Self.click(CGPoint(x: 5, y: 5), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .table }
            #expect(board.context?.selectionKind == .table)
            #expect(board.context?.selection == NoteTableCellRange(NoteTableCell(row: 0, column: 0), NoteTableCell(row: 1, column: 3)))
            #expect(board.context?.focused == clicked && board.context?.isEditingText == false && board.editing == "table")
            // The corner moves the table on a drag: one move, editing ends (TT-7).
            let start = board.frame
            Self.drag(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 55, y: 35), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.frame.origin != start.origin }
            #expect(board.frame.origin == CGPoint(x: start.minX + 50, y: start.minY + 30), "\(board.frame)")
            #expect(board.editing == nil)
        }

        @Test("At zoom 0.5 the standard UI's controls keep their size on the screen: the column + adds a column, the row − removes a row, the corner selects the table (TP-4)", .timeLimit(.minutes(1)))
        func controlsAtScreenSize() async {
            let board = Board()
            board.custom = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.viewport = Viewport(offset: CGPoint(x: 40, y: 40), zoom: 0.5)
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            // The table, (20, 20) 270 x 78 in the world, is at (50, 50) 135 x 39 on the screen.
            Base.doubleClick(CGPoint(x: 100, y: 65), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            // On the screen every control is 28 points, 6 from the table: the column buttons
            // at y 16...44, − x 191...219, + x 219...247. At the table's own size they would be
            // 14 points.
            Self.click(CGPoint(x: 236, y: 30), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.columnCount == 4 }
            #expect(board.table.columnCount == 4, "the column + at its screen size")
            // The row buttons in the row bar's column: − x 16...44, y 95...123.
            Self.click(CGPoint(x: 30, y: 109), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.rowCount == 2 }
            #expect(board.table.rowCount == 2, "the row − at its screen size")
            // The corner, 28 points at x 16...44, y 16...44.
            Self.click(CGPoint(x: 28, y: 28), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .table }
            #expect(board.context?.selectionKind == .table && board.editing == "table")
        }

        /// A press, moves and a release in this window's top-left coordinates.
        static func drag(from start: CGPoint, to end: CGPoint, in window: NSWindow) {
            func send(_ type: NSEvent.EventType, _ point: CGPoint) {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.x, y: Base.size.height - point.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { preconditionFailure("Could not create a mouse event") }
                NSApplication.shared.sendEvent(event)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            send(.leftMouseDown, start)
            for step in 1...8 {
                let t = CGFloat(step) / 8
                send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            }
            send(.leftMouseUp, end)
        }

        @Test("The standard UI: a drag selects cells, Merge merges them and focuses the merged cell, Unmerge splits it (Stage 3j TE-5)", .timeLimit(.minutes(1)))
        func standardMerge() async {
            let board = Board()
            board.custom = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            #expect(board.table.merges.isEmpty)
            // The table is at (20, 20), columns of 90 and rows of 26, one header row. Drag from
            // cell (1, 0) (x 20...110, y 46...72) to cell (2, 1) (x 110...200, y 72...98).
            Self.drag(from: CGPoint(x: 65, y: 59), to: CGPoint(x: 155, y: 85), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            // The Merge button sits below the table's trailing corner, from (294, 102).
            Self.click(CGPoint(x: 310, y: 109), in: window)
            let merged = NoteTableCellRange(NoteTableCell(row: 1, column: 0), NoteTableCell(row: 2, column: 1))
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.merges == [merged] }
            #expect(board.table.merges == [merged], "the dragged range merged")
            #expect(board.editing == "table", "merging keeps editing")
            // The merged cell is the active one; a double click on it edits its text.
            Self.click(CGPoint(x: 65, y: 59), count: 2, in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { window.firstResponder is NoteTextEditor.FocusingTextView }
            Base.type("M", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[1, 0] == "M" }
            #expect(board.table[1, 0] == "M")
            // The same place now unmerges the focused merged cell.
            Self.click(CGPoint(x: 310, y: 109), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.merges.isEmpty }
            #expect(board.table.merges.isEmpty, "Unmerge split it")
            #expect(board.table[1, 0] == "M", "the text stayed in the anchor")
        }

        @Test("A click on a table declared editsOnTap edits the table with the clicked cell selected and no text edited (Stage 3o TT-1, TT-5)", .timeLimit(.minutes(1)))
        func tapEditsTable() async {
            let board = Board()
            board.custom = false
            board.editsOnTap = true
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Cell (1, 1): x 110...200, y 46...72.
            Self.click(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.context != nil }
            #expect(board.editing == "table" && board.selection == ["table"])
            #expect(board.context?.focused == NoteTableCell(row: 1, column: 1))
            #expect(board.context?.selectionKind == nil && board.context?.selection == nil, "the click selects nothing in the table (TN-1)")
            #expect(board.context?.isEditingText == false)
            #expect(!(window.firstResponder is NoteTextEditor.FocusingTextView))
            let before = board.table
            Base.type("Z", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            #expect(board.table == before, "a click edits no text")
        }

        @Test("A double click on a cell of a table that is not edited yet edits that cell's text: the first click is the note's, the second the table's (Stage 3o TT-2)", .timeLimit(.minutes(1)))
        func doubleClickFromUnedited() async {
            let board = Board()
            board.custom = false
            board.editsOnTap = true
            let window = Self.makeWindow(board)
            defer { window.close() }
            // The two clicks of a person's double click, the table shown between them.
            Self.click(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(150), in: window)
            Self.click(CGPoint(x: 150, y: 60), count: 2, in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { window.firstResponder is NoteTextEditor.FocusingTextView }
            #expect(board.context?.isEditingText == true && board.context?.focused == NoteTableCell(row: 1, column: 1))
            Base.type("B", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[1, 1] == "B" }
            #expect(board.table[1, 1] == "B")
        }

        @Test("A drag on a table that is not edited moves it and edits nothing; without editsOnTap a click selects it only (Stage 3o TT-1)", .timeLimit(.minutes(1)))
        func dragAndUndeclared() async {
            let board = Board()
            board.custom = false
            board.editsOnTap = true
            let window = Self.makeWindow(board)
            defer { window.close() }
            let start = board.frame
            Self.drag(from: CGPoint(x: 150, y: 60), to: CGPoint(x: 200, y: 100), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.frame.origin != start.origin }
            #expect(board.frame.origin == CGPoint(x: start.minX + 50, y: start.minY + 40))
            #expect(board.editing == nil, "a press that moves is no tap")

            board.editsOnTap = false
            board.selection = []
            await InkIntegrationTests.settle(.milliseconds(200), in: window)
            Self.click(CGPoint(x: 200, y: 100), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.selection == ["table"] }
            #expect(board.selection == ["table"] && board.editing == nil)
        }

        /// Whether the standard UI's ring is drawn around the cell whose top-left corner is at
        /// `origin`: its 2-point stroke, 1 point in from the cell's top border, differs from the
        /// empty cell 8 points further in.
        static func ring(at origin: CGPoint, in window: NSWindow) -> Bool {
            let edge = NoteExtensionPointTests.color(in: window, at: CGPoint(x: origin.x + 40, y: origin.y + 2))
            let inside = NoteExtensionPointTests.color(in: window, at: CGPoint(x: origin.x + 40, y: origin.y + 10))
            return abs(edge.r - inside.r) + abs(edge.g - inside.g) + abs(edge.b - inside.b) > 0.15
        }

        @Test("A click enters a table with nothing selected: no ring, no merge; a second click selects the cell, the corner every cell with no ring (Stage 3r)", .timeLimit(.minutes(1)))
        func clickSelectsNothing() async throws {
            let board = Board()
            board.custom = false
            board.editsOnTap = true
            // No header row, so a whole-table selection could be merged.
            board.table.headerRowCount = 0
            let window = Self.makeWindow(board)
            defer { window.close() }
            // Cell (1, 1): x 110...200, y 46...72.
            let origin = CGPoint(x: 110, y: 46)
            #expect(!Self.ring(at: origin, in: window), "no ring before the table is edited")
            Self.click(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.context != nil }
            #expect(board.editing == "table")
            #expect(board.context?.focused == NoteTableCell(row: 1, column: 1))
            #expect(board.context?.selectionKind == nil && board.context?.selection == nil, "TN-1")
            #expect(board.context?.canMergeSelection == false && board.context?.canUnmerge == false, "TN-4")
            #expect(!Self.ring(at: origin, in: window), "TN-5: no ring while nothing is selected")

            // A second click, slower than a double click, selects the cell and rings it.
            try await Task.sleep(for: .milliseconds(600))
            Self.click(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.context?.selectionKind == .cell }
            #expect(board.context?.selectionKind == .cell)
            #expect(board.context?.selection == NoteTableCellRange(NoteTableCell(row: 1, column: 1), NoteTableCell(row: 1, column: 1)))
            #expect(board.context?.isEditingText == false)
            #expect(Self.ring(at: origin, in: window), "the selected cell has its ring")

            // The corner selects every cell; none of them is ringed. (`cacheDisplay` draws this
            // state black, the corner's tinted glass, so the ring rule is checked on its own.)
            Self.click(CGPoint(x: 5, y: 5), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .table }
            #expect(board.context?.selectionKind == .table)
            #expect(board.context?.focused == NoteTableCell(row: 1, column: 1), "TP-3: the active cell stays")
            #expect(!NoteStandardTableEditing.showsRing(.table) && !NoteStandardTableEditing.showsRing(nil), "TN-5")
            #expect(NoteStandardTableEditing.showsRing(.cell) && NoteStandardTableEditing.showsRing(.range))
            #expect(NoteStandardTableEditing.showsRing(.row(0)) && NoteStandardTableEditing.showsRing(.column(0)))
        }

        @Test("The table draws no selection; the note's decoration does (UI-9)", .timeLimit(.minutes(1)))
        func noSelectionInTable() async {
            func border(_ board: Board, _ window: NSWindow) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
                // Just outside the table's top border (y 20).
                NoteExtensionPointTests.color(in: window, at: CGPoint(x: 150, y: 19))
            }
            let board = Board()
            board.custom = false
            board.drawsSelection = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            let unselected = border(board, window)
            board.selection = ["table"]
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            #expect(border(board, window) == unselected, "no outline without the decoration")
            board.drawsSelection = true
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            #expect(border(board, window) != unselected, "the decoration outlines it")
        }
    }
}
#endif
