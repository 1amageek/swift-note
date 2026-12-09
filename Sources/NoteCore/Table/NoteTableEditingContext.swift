import SwiftUI

/// What a table's editing UI knows and can do (Stage 3i UI-7, Stage 3j). Geometry is in
/// the table's coordinates: the editing UI fills the table, top-leading at (0, 0).
///
/// The active cell (`focused`) is where selections start and Tab, Shift-Tab and Return move
/// from. Selection identifies the cells targeted by table actions, including range, row and
/// column selections; a table a click entered has none until something in it is selected
/// (Stage 3r TN-1). Whether the active cell's text is edited is a third state
/// (`isEditingText`, Stage 3o TT-3): selecting never starts it; a double tap or `editText`
/// does.
@MainActor
public struct NoteTableEditingContext {
    /// The action that defines the selection. Row and column indices are zero-based;
    /// `selection` includes any additional cells needed to cover whole merges.
    public enum SelectionKind: Equatable, Sendable {
        case cell
        case range
        case row(Int)
        case column(Int)
        /// The whole table (Stage 3p TP-3).
        case table
    }

    let layout: NoteTableLayout
    /// The active cell: a merge's anchor or an unmerged cell. Its text is edited while
    /// `isEditingText`.
    public let focused: NoteTableCell
    /// The selected cells, expanded to include every merge they touch; nil while nothing in
    /// the table is selected (a click entered it, Stage 3r TN-1).
    public let selection: NoteTableCellRange?
    /// What made the selection; nil exactly when `selection` is nil.
    public let selectionKind: SelectionKind?
    /// Whether the active cell's text is edited (TT-3).
    public let isEditingText: Bool
    /// The table: grid, fills and cells, without the active cell's text while it is edited.
    public let table: AnyView
    /// The text editor of the active cell while `isEditingText`, to place over its text
    /// rectangle (or anywhere); an empty view otherwise. Its Escape, Tab, Shift-Tab and Return
    /// go to the table's `commands`.
    public let editor: AnyView
    let pressCountProvider: () -> Int
    let focusHandler: (NoteTableCell) -> Void
    let columnHandler: (Int, CGFloat) -> Void
    let rowHandler: (Int, CGFloat) -> Void
    let endHandler: () -> Void
    let structureHandler: (Structure) -> Void
    let selectionHandler: (SelectionTarget) -> Void
    let textHandler: (NoteTableCell?) -> Void

    enum SelectionTarget {
        case cell(NoteTableCell)
        case extent(NoteTableCell)
        case row(Int)
        case column(Int)
        case table
        /// Nothing in the table (Stage 3r TN-1).
        case nothing

        @MainActor
        func resolve(in layout: NoteTableLayout, focused: NoteTableCell) -> (kind: SelectionKind, range: NoteTableCellRange)? {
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
            case .table:
                return (.table, NoteTableCellRange(NoteTableCell(row: 0, column: 0), NoteTableCell(row: rows - 1, column: columns - 1)))
            case .nothing:
                return nil
            }
        }
    }

    enum Structure {
        case insertRow(Int), removeRow(Int), insertColumn(Int), removeColumn(Int)
        case merge(NoteTableCellRange), unmerge(NoteTableCell)
    }

    init(
        layout: NoteTableLayout, focused: NoteTableCell, selection: NoteTableCellRange?, selectionKind: SelectionKind?,
        isEditingText: Bool, table: AnyView, editor: AnyView, pressCount: @escaping () -> Int,
        focusHandler: @escaping (NoteTableCell) -> Void, columnHandler: @escaping (Int, CGFloat) -> Void,
        rowHandler: @escaping (Int, CGFloat) -> Void, endHandler: @escaping () -> Void,
        structureHandler: @escaping (Structure) -> Void, selectionHandler: @escaping (SelectionTarget) -> Void,
        textHandler: @escaping (NoteTableCell?) -> Void
    ) {
        self.layout = layout
        self.focused = focused
        self.selection = selection
        self.selectionKind = selectionKind
        self.isEditingText = isEditingText
        self.table = table
        self.editor = editor
        self.pressCountProvider = pressCount
        self.focusHandler = focusHandler
        self.columnHandler = columnHandler
        self.rowHandler = rowHandler
        self.endHandler = endHandler
        self.structureHandler = structureHandler
        self.selectionHandler = selectionHandler
        self.textHandler = textHandler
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

    /// Makes a cell the active one (clamped into the table; a covered cell means its merge's
    /// anchor) and collapses the selection to it. Text editing stays as it is: Tab from an
    /// edited cell edits the next one (TT-4).
    public func focus(_ cell: NoteTableCell) {
        focusHandler(layout.range(of: cell.clamped(rows: rows, columns: columns)).anchor)
    }

    /// Makes a cell the active one and edits its text (TT-3): its editor takes the keyboard.
    /// A holding cell's text is edited in the next cell that takes text.
    public func editText(_ cell: NoteTableCell) {
        textHandler(layout.range(of: cell.clamped(rows: rows, columns: columns)).anchor)
    }

    /// Stops editing text; the selection and the active cell stay (TT-3).
    public func endTextEditing() { textHandler(nil) }

    /// The system's click or tap count of the latest press on the note, read when a tap
    /// ends: 2 or more is a double click or double tap (Stage 3o TT-2). The system decides
    /// the interval and the distance.
    public var pressCount: Int { pressCountProvider() }

    /// Selects a cell or its whole merge and makes its anchor the active cell if it can take
    /// text. Ends text editing (TT-4).
    public func selectCell(_ cell: NoteTableCell) {
        selectionHandler(.cell(cell.clamped(rows: rows, columns: columns)))
    }

    /// Selects the whole row (index clamped into the table) and any merges it touches. Makes
    /// the cell in that row in the active column the active cell if it can take text. Ends
    /// text editing (TT-4).
    public func selectRow(_ row: Int) {
        selectionHandler(.row(min(max(0, row), rows - 1)))
    }

    /// Selects the whole column (index clamped into the table) and any merges it touches. Makes
    /// the cell in that column in the active row the active cell if it can take text. Ends
    /// text editing (TT-4).
    public func selectColumn(_ column: Int) {
        selectionHandler(.column(min(max(0, column), columns - 1)))
    }

    /// Selects the whole table; the active cell stays where it is. Ends text editing (TT-4,
    /// Stage 3p TP-3).
    public func selectTable() {
        selectionHandler(.table)
    }

    /// Selects the range from the active cell to `cell` (clamped into the table). Ends text
    /// editing (TT-4).
    public func extendSelection(to cell: NoteTableCell) {
        selectionHandler(.extent(cell.clamped(rows: rows, columns: columns)))
    }

    /// Whether `mergeSelection()` merges: the selection has more than one cell, is not
    /// already one merge, and lies in the header rows or in the body rows. False while
    /// nothing is selected (TN-4).
    public var canMergeSelection: Bool {
        guard let selection else { return false }
        return selection.cellCount > 1
            && !layout.merges.contains(selection)
            && (selection.lastRow < layout.headerRowCount || selection.firstRow >= layout.headerRowCount)
    }

    /// Merges the selection into one cell (Stage 3j TM-2) and focuses it.
    public func mergeSelection() {
        guard canMergeSelection, let selection else { return }
        structureHandler(.merge(selection))
    }

    /// Whether the selection includes the focused merge; false while nothing is selected (TN-4).
    public var canUnmerge: Bool {
        guard let selection else { return false }
        return layout.merges.contains { $0.contains(focused) && selection.contains($0) }
    }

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
