/// An inclusive rectangle of table cells: a merged cell or a selected range (Stage 3j).
public struct NoteTableCellRange: Sendable, Hashable, Codable {
    public let firstRow: Int
    public let firstColumn: Int
    public let lastRow: Int
    public let lastColumn: Int

    /// The rectangle with `a` and `b` as opposite corners, in either order.
    public init(_ a: NoteTableCell, _ b: NoteTableCell) {
        firstRow = min(a.row, b.row)
        lastRow = max(a.row, b.row)
        firstColumn = min(a.column, b.column)
        lastColumn = max(a.column, b.column)
    }

    /// The single cell.
    public init(_ cell: NoteTableCell) {
        self.init(cell, cell)
    }

    /// The top-left cell, which holds a merged cell's text.
    public var anchor: NoteTableCell { NoteTableCell(row: firstRow, column: firstColumn) }

    public var rowCount: Int { lastRow - firstRow + 1 }
    public var columnCount: Int { lastColumn - firstColumn + 1 }
    public var cellCount: Int { rowCount * columnCount }

    public func contains(_ cell: NoteTableCell) -> Bool {
        (firstRow...lastRow).contains(cell.row) && (firstColumn...lastColumn).contains(cell.column)
    }

    public func contains(_ range: NoteTableCellRange) -> Bool {
        range.firstRow >= firstRow && range.lastRow <= lastRow
            && range.firstColumn >= firstColumn && range.lastColumn <= lastColumn
    }

    public func intersects(_ range: NoteTableCellRange) -> Bool {
        range.firstRow <= lastRow && range.lastRow >= firstRow
            && range.firstColumn <= lastColumn && range.lastColumn >= firstColumn
    }

    /// The smallest range containing both.
    func union(_ range: NoteTableCellRange) -> NoteTableCellRange {
        NoteTableCellRange(
            NoteTableCell(row: min(firstRow, range.firstRow), column: min(firstColumn, range.firstColumn)),
            NoteTableCell(row: max(lastRow, range.lastRow), column: max(lastColumn, range.lastColumn))
        )
    }

    /// The cells in reading order.
    var cells: [NoteTableCell] {
        (firstRow...lastRow).flatMap { row in
            (firstColumn...lastColumn).map { NoteTableCell(row: row, column: $0) }
        }
    }

    /// The same rectangle with other bounds; nil when they are empty.
    static func bounded(firstRow: Int, firstColumn: Int, lastRow: Int, lastColumn: Int) -> NoteTableCellRange? {
        guard firstRow <= lastRow, firstColumn <= lastColumn else { return nil }
        return NoteTableCellRange(
            NoteTableCell(row: firstRow, column: firstColumn), NoteTableCell(row: lastRow, column: lastColumn)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case firstRow, firstColumn, lastRow, lastColumn
    }

    /// Decodes any two corners; the bounds are put in order.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            NoteTableCell(
                row: try container.decode(Int.self, forKey: .firstRow),
                column: try container.decode(Int.self, forKey: .firstColumn)
            ),
            NoteTableCell(
                row: try container.decode(Int.self, forKey: .lastRow),
                column: try container.decode(Int.self, forKey: .lastColumn)
            )
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(firstRow, forKey: .firstRow)
        try container.encode(firstColumn, forKey: .firstColumn)
        try container.encode(lastRow, forKey: .lastRow)
        try container.encode(lastColumn, forKey: .lastColumn)
    }
}
