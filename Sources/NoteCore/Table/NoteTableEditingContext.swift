import SwiftUI

/// What a table's editing UI knows and can do (Stage 3i UI-7). Geometry is in the table's
/// coordinates: the editing UI fills the table, top-leading at (0, 0).
@MainActor
public struct NoteTableEditingContext {
    let layout: NoteTableLayout
    /// The focused cell, whose text the editor edits.
    public let focused: NoteTableCell
    /// The table drawn without the focused cell's text: grid, fills and the other cells.
    public let table: AnyView
    /// The text editor of the focused cell, to place over its text rectangle (or anywhere);
    /// its Escape, Tab, Shift-Tab and Return go to the table's `commands`.
    public let editor: AnyView
    let focusHandler: (NoteTableCell) -> Void
    let columnHandler: (Int, CGFloat) -> Void
    let rowHandler: (Int, CGFloat) -> Void
    let endHandler: () -> Void
    let structureHandler: (Structure) -> Void

    enum Structure {
        case insertRow(Int), removeRow(Int), insertColumn(Int), removeColumn(Int)
    }

    /// The smallest column width and row height the context sets.
    public static let minimumColumnWidth: CGFloat = 24
    public static let minimumRowHeight: CGFloat = 12

    public var size: CGSize { layout.size }
    public var rows: Int { layout.rowHeights.count }
    public var columns: Int { layout.columnWidths.count }
    public var columnWidths: [CGFloat] { layout.columnWidths }
    public var rowHeights: [CGFloat] { layout.rowHeights }
    /// The x of each column's trailing border.
    public var columnEdges: [CGFloat] { layout.columnEdges }
    /// The y of each row's bottom border.
    public var rowEdges: [CGFloat] { layout.rowEdges }

    public func cellRect(_ cell: NoteTableCell) -> CGRect { layout.cellRect(cell) }
    /// The cell's rectangle inside its padding, where its text is laid out.
    public func textRect(_ cell: NoteTableCell) -> CGRect { layout.textRect(cell) }
    /// The cell under a point, clamped into the table.
    public func cell(at point: CGPoint) -> NoteTableCell { layout.cell(at: point) }

    public var next: NoteTableCell { focused.next(rows: rows, columns: columns) }
    public var previous: NoteTableCell { focused.previous(rows: rows, columns: columns) }
    public var below: NoteTableCell { focused.below(rows: rows, columns: columns) }

    /// Focuses a cell (clamped into the table).
    public func focus(_ cell: NoteTableCell) { focusHandler(cell.clamped(rows: rows, columns: columns)) }
    /// Sets a column's minimum width, at least `minimumColumnWidth`.
    public func setColumnWidth(_ column: Int, to width: CGFloat) { columnHandler(column, width) }
    /// Sets a row's minimum height, at least `minimumRowHeight`; rows still grow to fit text.
    public func setRowHeight(_ row: Int, to height: CGFloat) { rowHandler(row, height) }
    /// Ends editing the table (the note's editing binding becomes nil).
    public func endEditing() { endHandler() }

    /// Inserts an empty row at `index` (clamped), as tall as the last row.
    public func insertRow(at index: Int) { structureHandler(.insertRow(index)) }
    /// Removes a row; the last remaining row stays.
    public func removeRow(_ index: Int) { structureHandler(.removeRow(index)) }
    /// Inserts an empty column at `index` (clamped), as wide as the last column.
    public func insertColumn(at index: Int) { structureHandler(.insertColumn(index)) }
    /// Removes a column; the last remaining column stays.
    public func removeColumn(_ index: Int) { structureHandler(.removeColumn(index)) }

    /// A column's name: A, B, …, Z, AA, AB, … (as in spreadsheets).
    public static func columnName(_ column: Int) -> String {
        var name = ""
        var value = max(0, column) + 1
        while value > 0 {
            let remainder = (value - 1) % 26
            name = String(UnicodeScalar(UInt8(65 + remainder))) + name
            value = (value - 1) / 26
        }
        return name
    }

    /// A row's name: 1, 2, 3, …
    public static func rowName(_ row: Int) -> String { String(max(0, row) + 1) }

    /// A cell's name, such as "B3".
    public static func cellName(_ cell: NoteTableCell) -> String { columnName(cell.column) + rowName(cell.row) }
}
