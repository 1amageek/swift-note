import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

@Suite("NoteTable")
@MainActor
struct NoteTableTests {

    @Test("Inserting and removing rows and columns keeps the cells rectangular", .timeLimit(.minutes(1)))
    func shape() {
        var table = NoteTableContent(rows: 2, columns: 3)
        table[0, 0] = "a"
        table.insertRow(at: 0)
        table.insertColumn(at: 1, width: 40)
        #expect(table.rowCount == 3 && table.columnCount == 4)
        #expect(table.cells.allSatisfy { $0.count == 4 })
        #expect(table[1, 0] == "a", "the old first row moved down")
        #expect(table.headerRowCount == 2, "inserting above the header grows the header")
        #expect(table.columnWidths[1] == 40)
        table.removeRow(at: 0)
        table.removeColumn(at: 1)
        #expect(table.rowCount == 2 && table.columnCount == 3 && table[0, 0] == "a")
        #expect(table.headerRowCount == 1)
    }

    @Test("The last row and column are never removed; out-of-range access is harmless", .timeLimit(.minutes(1)))
    func bounds() {
        var table = NoteTableContent(rows: 1, columns: 1)
        table.removeRow(at: 0)
        table.removeColumn(at: 0)
        #expect(table.rowCount == 1 && table.columnCount == 1)
        table[5, 5] = "x"
        #expect(table[5, 5] == "")
        #expect(table.cells == [[""]])
    }

    @Test("A malformed app value is normalized for layout", .timeLimit(.minutes(1)))
    func normalize() {
        var table = NoteTableContent(rows: 2, columns: 2)
        table.cells = [["only one"]]
        table.normalize()
        #expect(table.cells == [["only one", ""], ["", ""]])
    }

    @Test("Tab, Shift-Tab and Return move between cells and wrap", .timeLimit(.minutes(1)))
    func navigation() {
        let rows = 2, columns = 3
        #expect(NoteTableCell(row: 0, column: 2).next(rows: rows, columns: columns) == NoteTableCell(row: 1, column: 0))
        #expect(NoteTableCell(row: 1, column: 2).next(rows: rows, columns: columns) == NoteTableCell(row: 0, column: 0))
        #expect(NoteTableCell(row: 1, column: 0).previous(rows: rows, columns: columns) == NoteTableCell(row: 0, column: 2))
        #expect(NoteTableCell(row: 0, column: 0).previous(rows: rows, columns: columns) == NoteTableCell(row: 1, column: 2))
        #expect(NoteTableCell(row: 0, column: 1).below(rows: rows, columns: columns) == NoteTableCell(row: 1, column: 1))
        #expect(NoteTableCell(row: 1, column: 1).below(rows: rows, columns: columns) == NoteTableCell(row: 1, column: 1))
    }

    @Test("The active cell is clamped when the table shrinks", .timeLimit(.minutes(1)))
    func clamp() {
        #expect(NoteTableCell(row: 4, column: 7).clamped(rows: 2, columns: 3) == NoteTableCell(row: 1, column: 2))
        #expect(NoteTableCell(row: -1, column: -1).clamped(rows: 2, columns: 3) == NoteTableCell(row: 0, column: 0))
        // Navigation from a stale cell starts from its clamped position.
        #expect(NoteTableCell(row: 9, column: 9).next(rows: 2, columns: 3) == NoteTableCell(row: 0, column: 0))
    }

    @Test("Rows grow to fit multi-line text; size and hit testing follow the grid", .timeLimit(.minutes(1)))
    func layout() {
        var table = NoteTableContent(rows: 2, columns: 2, columnWidth: 80, rowHeight: 24, headerRowCount: 0)
        let context = EnvironmentValues().fontResolutionContext
        let single = NoteTableLayout(content: table, font: .system(size: 13), fontContext: context, scheme: .light)
        #expect(single.rowHeights == [24, 24])
        #expect(single.size == CGSize(width: 160, height: 48))
        table[1, 1] = "one\ntwo\nthree"
        let grown = NoteTableLayout(content: table, font: .system(size: 13), fontContext: context, scheme: .light)
        #expect(grown.rowHeights[0] == 24)
        #expect(grown.rowHeights[1] > 40, "three lines of 13 pt text")
        #expect(grown.cell(at: CGPoint(x: 100, y: 30)) == NoteTableCell(row: 1, column: 1))
        #expect(grown.cell(at: CGPoint(x: 5, y: 5)) == NoteTableCell(row: 0, column: 0))
        #expect(grown.cell(at: CGPoint(x: 999, y: 999)) == NoteTableCell(row: 1, column: 1), "clamped into the table")
    }

    @Test("Resizing a table scales columns and rows to the size; rows never get shorter than their text", .timeLimit(.minutes(1)))
    func resize() {
        let context = EnvironmentValues().fontResolutionContext
        var table = NoteTableContent(rows: 2, columns: 2, columnWidth: 60, rowHeight: 30, headerRowCount: 0)
        table[0, 0] = "x"
        table.columnWidths = [40, 80]
        table.resize(to: CGSize(width: 240, height: 120), font: .system(size: 13))
        #expect(table.columnWidths == [80, 160])
        #expect(table.minimumRowHeights == [60, 60])
        let natural = NoteTableLayout(content: table, font: .system(size: 13), fontContext: context, scheme: .light)
        #expect(natural.size == CGSize(width: 240, height: 120), "the table's own size is the requested size")

        var squeezed = table
        squeezed.resize(to: CGSize(width: 240, height: 10), font: .system(size: 13))
        let text = NoteTableLayout(content: NoteTableContent(rows: 1, columns: 1, columnWidth: 160, rowHeight: 1, headerRowCount: 0),
                                   font: .system(size: 13), fontContext: context, scheme: .light).rowHeights[0]
        #expect(squeezed.minimumRowHeights.allSatisfy { $0 >= text }, "rows keep their text height")
        #expect(squeezed.minimumRowHeights.reduce(0, +) > 10)
    }

    @Test("A resize that keeps the height keeps the row minimums; text no longer needed lets rows shrink back (T-R1)", .timeLimit(.minutes(1)))
    func widthOnlyResizeKeepsMinimums() {
        let context = EnvironmentValues().fontResolutionContext
        var table = NoteTableContent(rows: 2, columns: 1, columnWidth: 160, rowHeight: 28, headerRowCount: 0)
        table[1, 0] = "one\ntwo\nthree"
        let before = NoteTableLayout(content: table, font: .system(size: 13), fontContext: context, scheme: .light)
        #expect(before.rowHeights[1] > 28)
        table.resize(to: CGSize(width: 161, height: before.size.height), font: .system(size: 13))
        #expect(table.columnWidths == [161])
        #expect(table.minimumRowHeights == [28, 28], "the app's minimums survive a width-only resize")
        table[1, 0] = ""
        let cleared = NoteTableLayout(content: table, font: .system(size: 13), fontContext: context, scheme: .light)
        #expect(cleared.rowHeights == [28, 28], "the row returns to its minimum")
    }

    @Test("A table drawn at another size fills it", .timeLimit(.minutes(1)))
    func fillLayout() {
        let context = EnvironmentValues().fontResolutionContext
        let table = NoteTableContent(rows: 2, columns: 3, columnWidth: 50, rowHeight: 30, headerRowCount: 0)
        let filled = NoteTableLayout(content: table, font: .system(size: 13), fitting: CGSize(width: 300, height: 90), fontContext: context, scheme: .light)
        #expect(filled.columnWidths == [100, 100, 100])
        #expect(filled.rowHeights == [45, 45])
        #expect(filled.columnEdges == [100, 200, 300])
        #expect(filled.rowEdges == [45, 90])
    }
}
