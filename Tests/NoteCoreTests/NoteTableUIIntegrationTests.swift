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
            @ObservationIgnored var context: NoteTableEditingContext?
        }

        struct Item: Identifiable { let id: String; var frame: CGRect }

        /// The app's editing UI: the focused cell is filled yellow (no ring), a single click
        /// does nothing, a double click focuses the clicked cell.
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
                        .gesture(SpatialTapGesture(count: 2).onEnded { context.focus(context.cell(at: $0.location)) })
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
                Note(selection: $board.selection, editing: $board.editing) {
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

        /// One click in this window's top-left coordinates.
        static func click(_ point: CGPoint, in window: NSWindow) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.x, y: Base.size.height - point.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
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
            Base.key(53, "\u{1b}", in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.editing == nil }
            #expect(board.editing == nil, "Escape, the default's")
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

        @Test("The standard UI: a click focuses the clicked cell (UI-6)", .timeLimit(.minutes(1)))
        func standardClickFocus() async {
            let board = Board()
            board.custom = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            // One click on cell (2, 0): x 20...110, y 72...98.
            Self.click(CGPoint(x: 60, y: 85), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window)
            Base.type("Q", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[2, 0] == "Q" }
            #expect(board.table[2, 0] == "Q" && board.table[1, 1].isEmpty)
            let clicked = NoteTableCell(row: 2, column: 0)
            #expect(board.context?.selectionKind == .cell)
            #expect(board.context?.selection == NoteTableCellRange(clicked, clicked))
        }

        @Test("The standard UI adds and removes rows and columns, selects whole rows and columns, and ends editing", .timeLimit(.minutes(1)))
        func standardStructure() async {
            let board = Board()
            board.custom = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.doubleClick(CGPoint(x: 150, y: 60), in: window)
            await InkIntegrationTests.settle(.milliseconds(400), in: window) { board.editing == "table" }
            // The table is at (20, 20), 270 x 78; the column bar is 18 points above it, the
            // row bar 18 points to its leading side. The column buttons follow the bar at
            // x 294: − 294...308, + 310...324.
            Self.click(CGPoint(x: 317, y: 9), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.columnCount == 4 }
            #expect(board.table.columnCount == 4, "+ added a column")
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.frame.width == 360 }
            #expect(board.frame.width == 360, "the table refit")
            // The row buttons are below the row bar at y 102: − at x 2...16.
            Self.click(CGPoint(x: 9, y: 109), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.rowCount == 2 }
            #expect(board.table.rowCount == 2, "− removed the last row")
            #expect(board.editing == "table", "the buttons keep editing")
            // Column C's header (x 200...290) selects C and focuses its cell in row 1.
            Self.click(CGPoint(x: 245, y: 9), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.context?.selectionKind == .column(2) }
            #expect(board.context?.selectionKind == .column(2))
            #expect(board.context?.selection == NoteTableCellRange(NoteTableCell(row: 0, column: 2), NoteTableCell(row: 1, column: 2)))
            Base.type("C", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[1, 2] == "C" }
            #expect(board.table[1, 2] == "C")
            Self.click(CGPoint(x: 9, y: 33), in: window)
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
            // The corner button ends editing.
            Self.click(CGPoint(x: 9, y: 9), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.editing == nil }
            #expect(board.editing == nil)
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
            // The merged cell is focused: typing goes to its anchor.
            Base.type("M", in: window)
            await InkIntegrationTests.settle(.milliseconds(200), in: window) { board.table[1, 0] == "M" }
            #expect(board.table[1, 0] == "M")
            // The same place now unmerges the focused merged cell.
            Self.click(CGPoint(x: 310, y: 109), in: window)
            await InkIntegrationTests.settle(.milliseconds(300), in: window) { board.table.merges.isEmpty }
            #expect(board.table.merges.isEmpty, "Unmerge split it")
            #expect(board.table[1, 0] == "M", "the text stayed in the anchor")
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
