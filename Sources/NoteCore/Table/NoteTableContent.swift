import CoreGraphics
import SwiftUI

/// The data of a table: column widths, row minimum heights and cell strings. The app
/// owns it; `NoteTable` displays and edits it through a binding.
///
/// `cells` is rectangular: one row per entry of `minimumRowHeights`, one string per
/// entry of `columnWidths`. The mutating helpers keep that shape.
public struct NoteTableContent: Sendable, Hashable, Codable {

    public var columnWidths: [CGFloat]
    public var minimumRowHeights: [CGFloat]
    public var cells: [[String]]
    /// Number of leading rows drawn as headers.
    public var headerRowCount: Int

    public init(rows: Int, columns: Int, columnWidth: CGFloat = 100, rowHeight: CGFloat = 28, headerRowCount: Int = 1) {
        let rows = max(1, rows)
        let columns = max(1, columns)
        self.columnWidths = Array(repeating: columnWidth, count: columns)
        self.minimumRowHeights = Array(repeating: rowHeight, count: rows)
        self.cells = Array(repeating: Array(repeating: "", count: columns), count: rows)
        self.headerRowCount = min(max(0, headerRowCount), rows)
    }

    /// Makes the table `size`: column widths proportional to the current ones, row
    /// heights proportional to the rows' current heights but never shorter than their
    /// text, so the result can be taller than `size` (T-R1). When `size` keeps the
    /// table's current height, the row minimums stay as they are.
    ///
    /// Apply it when the note reports a `.resize` of the table, with the font and style
    /// given to `NoteTable`:
    ///
    /// ```swift
    /// case .resize(let change) where item.isTable:
    ///     item.table.resize(to: change.after.size, font: .body)
    ///     item.frame = change.after   // the table's fit request settles the height
    /// ```
    ///
    /// Fonts are resolved in the default environment.
    @MainActor
    public mutating func resize(to size: CGSize, font: Font = .body, style: NoteTableStyle = .standard) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let fontContext = EnvironmentValues().fontResolutionContext
        let current = NoteTableLayout(content: self, font: font, style: style, fontContext: fontContext, scheme: .light)
        let layout = NoteTableLayout(content: self, font: font, style: style, fitting: size, fontContext: fontContext, scheme: .light)
        normalize()
        columnWidths = layout.columnWidths
        // Rows take the dragged height only when the height was resized; a width-only
        // resize keeps the app's minimums, so rows follow their text (and shrink back
        // when it is removed) instead of keeping the text's height.
        if abs(size.height - current.size.height) > 0.5 {
            minimumRowHeights = layout.rowHeights
        }
    }

    public var rowCount: Int { minimumRowHeights.count }
    public var columnCount: Int { columnWidths.count }

    /// The string at a cell; empty outside the table or for a missing cell.
    public subscript(row: Int, column: Int) -> String {
        get {
            guard cells.indices.contains(row), cells[row].indices.contains(column) else { return "" }
            return cells[row][column]
        }
        set {
            guard row >= 0, row < rowCount, column >= 0, column < columnCount else { return }
            normalize()
            cells[row][column] = newValue
        }
    }

    public mutating func insertRow(at index: Int, height: CGFloat? = nil) {
        normalize()
        let index = min(max(0, index), rowCount)
        minimumRowHeights.insert(height ?? minimumRowHeights.last ?? 28, at: index)
        cells.insert(Array(repeating: "", count: columnCount), at: index)
        if index < headerRowCount { headerRowCount += 1 }
    }

    /// Removes a row; the last row is never removed.
    public mutating func removeRow(at index: Int) {
        guard rowCount > 1, minimumRowHeights.indices.contains(index) else { return }
        normalize()
        minimumRowHeights.remove(at: index)
        cells.remove(at: index)
        if index < headerRowCount { headerRowCount -= 1 }
    }

    public mutating func insertColumn(at index: Int, width: CGFloat? = nil) {
        normalize()
        let index = min(max(0, index), columnCount)
        columnWidths.insert(width ?? columnWidths.last ?? 100, at: index)
        for row in cells.indices { cells[row].insert("", at: index) }
    }

    /// Removes a column; the last column is never removed.
    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, columnWidths.indices.contains(index) else { return }
        normalize()
        columnWidths.remove(at: index)
        for row in cells.indices { cells[row].remove(at: index) }
    }

    /// Pads or trims `cells` to the shape given by the widths and heights.
    private enum CodingKeys: String, CodingKey {
        case columnWidths, minimumRowHeights, cells, headerRowCount
    }

    /// Decodes and normalizes (Stage 3f D-1): cells follow the counts of the widths and
    /// heights, the header count is clamped. A size that is not finite or is negative is
    /// corrupt data.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let columnWidths = try container.decode([CGFloat].self, forKey: .columnWidths)
        let minimumRowHeights = try container.decode([CGFloat].self, forKey: .minimumRowHeights)
        for size in columnWidths + minimumRowHeights where !size.isFinite || size < 0 {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: container.codingPath,
                debugDescription: "A table width or height is not finite or is negative."
            ))
        }
        self.columnWidths = columnWidths
        self.minimumRowHeights = minimumRowHeights
        self.cells = try container.decode([[String]].self, forKey: .cells)
        self.headerRowCount = try container.decode(Int.self, forKey: .headerRowCount)
        normalize()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(columnWidths, forKey: .columnWidths)
        try container.encode(minimumRowHeights, forKey: .minimumRowHeights)
        try container.encode(cells, forKey: .cells)
        try container.encode(headerRowCount, forKey: .headerRowCount)
    }

    mutating func normalize() {
        if cells.count > rowCount { cells.removeLast(cells.count - rowCount) }
        while cells.count < rowCount { cells.append([]) }
        for row in cells.indices {
            if cells[row].count > columnCount { cells[row].removeLast(cells[row].count - columnCount) }
            while cells[row].count < columnCount { cells[row].append("") }
        }
        headerRowCount = min(max(0, headerRowCount), rowCount)
    }
}
