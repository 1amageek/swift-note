/// A cell of a table, and the moves between cells the standard keys use (Stage 3i UI-6).
public struct NoteTableCell: Sendable, Hashable {
    public var row: Int
    public var column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }

    /// The cell clamped into a table of the given shape.
    public func clamped(rows: Int, columns: Int) -> NoteTableCell {
        NoteTableCell(row: min(max(0, row), max(0, rows - 1)), column: min(max(0, column), max(0, columns - 1)))
    }

    /// Next cell in reading order, wrapping from the last cell to the first (Tab).
    public func next(rows: Int, columns: Int) -> NoteTableCell {
        let cell = clamped(rows: rows, columns: columns)
        if cell.column + 1 < columns { return NoteTableCell(row: cell.row, column: cell.column + 1) }
        if cell.row + 1 < rows { return NoteTableCell(row: cell.row + 1, column: 0) }
        return NoteTableCell(row: 0, column: 0)
    }

    /// Previous cell in reading order, wrapping from the first cell to the last (Shift-Tab).
    public func previous(rows: Int, columns: Int) -> NoteTableCell {
        let cell = clamped(rows: rows, columns: columns)
        if cell.column > 0 { return NoteTableCell(row: cell.row, column: cell.column - 1) }
        if cell.row > 0 { return NoteTableCell(row: cell.row - 1, column: columns - 1) }
        return NoteTableCell(row: rows - 1, column: columns - 1)
    }

    /// The cell below; stays in the last row (Return).
    public func below(rows: Int, columns: Int) -> NoteTableCell {
        let cell = clamped(rows: rows, columns: columns)
        return NoteTableCell(row: min(cell.row + 1, rows - 1), column: cell.column)
    }
}
