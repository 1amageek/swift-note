import SwiftUI

/// What a table's editing UI knows and can do (Stage 3i UI-7, Stage 3j). Geometry is in
/// the table's coordinates: the editing UI fills the table, top-leading at (0, 0).
///
/// Focus identifies the cell's text editor. Selection identifies the cells targeted by
/// table actions, including range, row and column selections.
@MainActor
public struct NoteTableEditingContext {
    /// The action that defines the selection. Row and column indices are zero-based;
    /// `selection` includes any additional cells needed to cover whole merges.
    public enum SelectionKind: Equatable, Sendable {
        case cell
        case range
        case row(Int)
        case column(Int)
    }

    let layout: NoteTableLayout
    /// The focused cell, whose text the editor edits: a merge's anchor or an unmerged cell.
    public let focused: NoteTableCell
    /// The selected cells, expanded to include every merge they touch.
    public let selection: NoteTableCellRange
    public let selectionKind: SelectionKind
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
    let selectionHandler: (SelectionTarget) -> Void

    enum SelectionTarget {
        case cell(NoteTableCell)
        case extent(NoteTableCell)
        case row(Int)
        case column(Int)

        @MainActor
        func resolve(in layout: NoteTableLayout, focused: NoteTableCell) -> (kind: SelectionKind, range: NoteTableCellRange) {
            let rows = layout.rowHeights.count
            let columns = layout.columnWidths.count
            switch self {
            case .cell(let cell):
                return (.cell, layout.range(of: cell.clamped(rows: rows, columns: columns)))
            case .extent(let cell):
                let range = NoteTableCellRange(focused, cell.clamped(rows: rows, columns: columns))
                return (.range, layout.expanded(range))
            case .row(let index):
                let row = min(max(0, index), rows - 1)
                let range = NoteTableCellRange(NoteTableCell(row: row, column: 0), NoteTableCell(row: row, column: columns - 1))
                return (.row(row), layout.expanded(range))
            case .column(let index):
                let column = min(max(0, index), columns - 1)
                let range = NoteTableCellRange(NoteTableCell(row: 0, column: column), NoteTableCell(row: rows - 1, column: column))
                return (.column(column), layout.expanded(range))
            }
        }
    }

    enum Structure {
        case insertRow(Int), removeRow(Int), insertColumn(Int), removeColumn(Int)
        case merge(NoteTableCellRange), unmerge(NoteTableCell)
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

    /// A cell's rectangle; for any cell of a merge, the merged rectangle.
    public func cellRect(_ cell: NoteTableCell) -> CGRect { layout.cellRect(cell) }
    /// The rectangle of a range of cells, such as `selection`.
    public func rect(of range: NoteTableCellRange) -> CGRect { layout.rect(of: range) }
    /// The merged cells.
    public var merges: [NoteTableCellRange] { layout.merges }
    /// The merge containing a cell, or the single cell.
    public func range(of cell: NoteTableCell) -> NoteTableCellRange { layout.range(of: cell) }
    /// The cell's rectangle inside its padding, where its text is laid out.
    public func textRect(_ cell: NoteTableCell) -> CGRect { layout.textRect(cell) }
    /// The cell under a point, clamped into the table; in a merged cell, its anchor.
    public func cell(at point: CGPoint) -> NoteTableCell { layout.cell(at: point) }

    /// The next cell in reading order (Tab), skipping cells covered by merges.
    public var next: NoteTableCell { layout.next(after: focused) }
    /// The previous cell in reading order (Shift-Tab), skipping covered cells.
    public var previous: NoteTableCell { layout.previous(before: focused) }
    /// The cell below the focused cell or merge (Return); it stays in the last row.
    public var below: NoteTableCell { layout.below(focused) }

    /// Focuses a cell (clamped into the table; a covered cell focuses its merge's anchor)
    /// and collapses the selection to it.
    public func focus(_ cell: NoteTableCell) {
        focusHandler(layout.range(of: cell.clamped(rows: rows, columns: columns)).anchor)
    }

    /// Selects a cell or its whole merge. Moves text focus to its anchor if it can take focus.
    public func selectCell(_ cell: NoteTableCell) {
        selectionHandler(.cell(cell.clamped(rows: rows, columns: columns)))
    }

    /// Selects the whole row (index clamped into the table) and any merges it touches.
    /// Moves text focus to the cell in that row in the focused column if it can take focus.
    public func selectRow(_ row: Int) {
        selectionHandler(.row(min(max(0, row), rows - 1)))
    }

    /// Selects the whole column (index clamped into the table) and any merges it touches.
    /// Moves text focus to the cell in that column in the focused row if it can take focus.
    public func selectColumn(_ column: Int) {
        selectionHandler(.column(min(max(0, column), columns - 1)))
    }

    /// Selects the range from the focused cell to `cell` (clamped into the table).
    public func extendSelection(to cell: NoteTableCell) {
        selectionHandler(.extent(cell.clamped(rows: rows, columns: columns)))
    }

    /// Whether `mergeSelection()` merges: the selection has more than one cell, is not
    /// already one merge, and lies in the header rows or in the body rows.
    public var canMergeSelection: Bool {
        selection.cellCount > 1
            && !layout.merges.contains(selection)
            && (selection.lastRow < layout.headerRowCount || selection.firstRow >= layout.headerRowCount)
    }

    /// Merges the selection into one cell (Stage 3j TM-2) and focuses it.
    public func mergeSelection() {
        guard canMergeSelection else { return }
        structureHandler(.merge(selection))
    }

    /// Whether the selection includes the focused merge.
    public var canUnmerge: Bool { layout.merges.contains { $0.contains(focused) && selection.contains($0) } }

    /// Unmerges the focused merge; its text stays in the anchor.
    public func unmerge() {
        guard canUnmerge else { return }
        structureHandler(.unmerge(focused))
    }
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
