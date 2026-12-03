import CoreGraphics
import SwiftUI

/// The data of a table: column widths, row minimum heights and cell strings. The app
/// owns it; `NoteTable` displays and edits it through a binding.
///
/// `cells` is rectangular: one row per entry of `minimumRowHeights`, one string per
/// entry of `columnWidths`. The mutating helpers keep that shape.
///
/// `merges` are merged cells (Stage 3j): each is inside the table, has two cells or more,
/// lies in the header rows or in the body rows, and overlaps no other; only its anchor
/// (top-left cell) holds text. The mutating helpers keep this; other values are
/// normalized (TM-5).
public struct NoteTableContent: Sendable, Hashable, Codable {

    public var columnWidths: [CGFloat]
    public var minimumRowHeights: [CGFloat]
    public var cells: [[String]]
    /// Number of leading rows drawn as headers.
    public var headerRowCount: Int
    /// Merged cells (Stage 3j TM-1).
    public var merges: [NoteTableCellRange]
    /// Contents of the note held by cells (Stage 3k TS-1).
    public internal(set) var held: [NoteTableHeldContent]

    public init(rows: Int, columns: Int, columnWidth: CGFloat = 100, rowHeight: CGFloat = 28, headerRowCount: Int = 1) {
        let rows = max(1, rows)
        let columns = max(1, columns)
        self.columnWidths = Array(repeating: columnWidth, count: columns)
        self.minimumRowHeights = Array(repeating: rowHeight, count: rows)
        self.cells = Array(repeating: Array(repeating: "", count: columns), count: rows)
        self.headerRowCount = min(max(0, headerRowCount), rows)
        self.merges = []
        self.held = []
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

    /// The string at a cell; empty outside the table or for a missing cell. Writing a cell
    /// covered by a merge writes the merge's anchor (TM-3).
    public subscript(row: Int, column: Int) -> String {
        get {
            guard cells.indices.contains(row), cells[row].indices.contains(column) else { return "" }
            return cells[row][column]
        }
        set {
            guard row >= 0, row < rowCount, column >= 0, column < columnCount else { return }
            normalize()
            let target = anchor(of: NoteTableCell(row: row, column: column))
            // TS-2: a cell holding a content takes no text.
            guard heldContent(at: target) == nil else { return }
            cells[target.row][target.column] = newValue
        }
    }

    // MARK: - Merged cells (Stage 3j)

    /// Merges `range` into one cell (TM-2): every non-empty text of the range, joined in
    /// reading order with a line break, goes to its anchor and the other cells are
    /// emptied; merges inside the range are absorbed. Returns false, changing nothing,
    /// when the range is not a valid merge (TM-1) or partly overlaps a merge.
    @discardableResult
    public mutating func merge(_ range: NoteTableCellRange) -> Bool {
        normalize()
        guard isValidMerge(range) else { return false }
        let touched = merges.filter { $0.intersects(range) }
        guard touched.allSatisfy({ range.contains($0) }) else { return false }
        let texts = range.cells.map { cells[$0.row][$0.column] }.filter { !$0.isEmpty }
        // TS-4: one held content, and then no text.
        let inside = held.filter { range.contains($0.cell) }
        guard inside.isEmpty || (inside.count == 1 && texts.isEmpty) else { return false }
        for cell in range.cells { cells[cell.row][cell.column] = "" }
        cells[range.firstRow][range.firstColumn] = texts.joined(separator: "\n")
        merges.removeAll { range.contains($0) }
        merges.append(range)
        moveHeld { range.contains($0) ? range.anchor : $0 }
        return true
    }

    /// Unmerges the merge containing `cell`; its text stays in the anchor. Returns false
    /// when no merge contains it.
    @discardableResult
    public mutating func unmerge(containing cell: NoteTableCell) -> Bool {
        guard let index = merges.firstIndex(where: { $0.contains(cell) }) else { return false }
        merges.remove(at: index)
        return true
    }

    /// The merge containing `cell`, if any.
    public func mergedRange(containing cell: NoteTableCell) -> NoteTableCellRange? {
        merges.first { $0.contains(cell) }
    }

    /// The cell holding `cell`'s text: its merge's anchor, or the cell itself.
    func anchor(of cell: NoteTableCell) -> NoteTableCell {
        mergedRange(containing: cell)?.anchor ?? cell
    }

    /// The merge or the single cell containing `cell`.
    func range(of cell: NoteTableCell) -> NoteTableCellRange {
        mergedRange(containing: cell) ?? NoteTableCellRange(cell)
    }

    /// TM-1 without the overlap rule: inside the table, two cells or more, not crossing
    /// the header boundary.
    func isValidMerge(_ range: NoteTableCellRange) -> Bool {
        range.firstRow >= 0 && range.firstColumn >= 0
            && range.lastRow < rowCount && range.lastColumn < columnCount
            && range.cellCount >= 2
            && (range.lastRow < headerRowCount || range.firstRow >= headerRowCount)
    }

    public mutating func insertRow(at index: Int, height: CGFloat? = nil) {
        normalize()
        let index = min(max(0, index), rowCount)
        minimumRowHeights.insert(height ?? minimumRowHeights.last ?? 28, at: index)
        cells.insert(Array(repeating: "", count: columnCount), at: index)
        if index < headerRowCount { headerRowCount += 1 }
        moveHeld { $0.row >= index ? NoteTableCell(row: $0.row + 1, column: $0.column) : $0 }
        // TM-4: inside a merge widens it, before it moves it.
        merges = merges.compactMap { merge in
            if index <= merge.firstRow {
                return .bounded(firstRow: merge.firstRow + 1, firstColumn: merge.firstColumn, lastRow: merge.lastRow + 1, lastColumn: merge.lastColumn)
            }
            if index <= merge.lastRow {
                return .bounded(firstRow: merge.firstRow, firstColumn: merge.firstColumn, lastRow: merge.lastRow + 1, lastColumn: merge.lastColumn)
            }
            return merge
        }
        normalize()
    }

    /// Removes a row; the last row is never removed.
    public mutating func removeRow(at index: Int) {
        guard rowCount > 1, minimumRowHeights.indices.contains(index) else { return }
        normalize()
        // TM-4: the anchor's text moves to the cell that becomes the anchor.
        for merge in merges where merge.firstRow == index && merge.rowCount > 1 {
            cells[index + 1][merge.firstColumn] = cells[index][merge.firstColumn]
        }
        // TS-3: an anchor that survives the removal keeps its name.
        let surviving = Set(merges.filter { $0.firstRow == index && $0.rowCount > 1 }.map(\.anchor))
        moveHeld { cell in
            if cell.row == index { return surviving.contains(cell) ? cell : nil }
            return cell.row > index ? NoteTableCell(row: cell.row - 1, column: cell.column) : cell
        }
        minimumRowHeights.remove(at: index)
        cells.remove(at: index)
        if index < headerRowCount { headerRowCount -= 1 }
        merges = merges.compactMap { merge in
            if index < merge.firstRow {
                return .bounded(firstRow: merge.firstRow - 1, firstColumn: merge.firstColumn, lastRow: merge.lastRow - 1, lastColumn: merge.lastColumn)
            }
            if index <= merge.lastRow {
                return .bounded(firstRow: merge.firstRow, firstColumn: merge.firstColumn, lastRow: merge.lastRow - 1, lastColumn: merge.lastColumn)
            }
            return merge
        }
        normalize()
    }

    public mutating func insertColumn(at index: Int, width: CGFloat? = nil) {
        normalize()
        let index = min(max(0, index), columnCount)
        columnWidths.insert(width ?? columnWidths.last ?? 100, at: index)
        for row in cells.indices { cells[row].insert("", at: index) }
        moveHeld { $0.column >= index ? NoteTableCell(row: $0.row, column: $0.column + 1) : $0 }
        merges = merges.compactMap { merge in
            if index <= merge.firstColumn {
                return .bounded(firstRow: merge.firstRow, firstColumn: merge.firstColumn + 1, lastRow: merge.lastRow, lastColumn: merge.lastColumn + 1)
            }
            if index <= merge.lastColumn {
                return .bounded(firstRow: merge.firstRow, firstColumn: merge.firstColumn, lastRow: merge.lastRow, lastColumn: merge.lastColumn + 1)
            }
            return merge
        }
        normalize()
    }

    /// Removes a column; the last column is never removed.
    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, columnWidths.indices.contains(index) else { return }
        normalize()
        for merge in merges where merge.firstColumn == index && merge.columnCount > 1 {
            cells[merge.firstRow][index + 1] = cells[merge.firstRow][index]
        }
        let surviving = Set(merges.filter { $0.firstColumn == index && $0.columnCount > 1 }.map(\.anchor))
        moveHeld { cell in
            if cell.column == index { return surviving.contains(cell) ? cell : nil }
            return cell.column > index ? NoteTableCell(row: cell.row, column: cell.column - 1) : cell
        }
        columnWidths.remove(at: index)
        for row in cells.indices { cells[row].remove(at: index) }
        merges = merges.compactMap { merge in
            if index < merge.firstColumn {
                return .bounded(firstRow: merge.firstRow, firstColumn: merge.firstColumn - 1, lastRow: merge.lastRow, lastColumn: merge.lastColumn - 1)
            }
            if index <= merge.lastColumn {
                return .bounded(firstRow: merge.firstRow, firstColumn: merge.firstColumn, lastRow: merge.lastRow, lastColumn: merge.lastColumn - 1)
            }
            return merge
        }
        normalize()
    }

    /// Pads or trims `cells` to the shape given by the widths and heights.
    private enum CodingKeys: String, CodingKey {
        case columnWidths, minimumRowHeights, cells, headerRowCount, merges, held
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
        // Tables saved before Stage 3j have no merges (TM-5).
        self.merges = try container.decodeIfPresent([NoteTableCellRange].self, forKey: .merges) ?? []
        // Tables saved before Stage 3k hold nothing (TS-6).
        self.held = try container.decodeIfPresent([NoteTableHeldContent].self, forKey: .held) ?? []
        normalize()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(columnWidths, forKey: .columnWidths)
        try container.encode(minimumRowHeights, forKey: .minimumRowHeights)
        try container.encode(cells, forKey: .cells)
        try container.encode(headerRowCount, forKey: .headerRowCount)
        // A table without merges encodes as before Stage 3j.
        if !merges.isEmpty {
            try container.encode(merges, forKey: .merges)
        }
        // A table that holds nothing encodes as before Stage 3k.
        if !held.isEmpty {
            try container.encode(held, forKey: .held)
        }
    }

    mutating func normalize() {
        if cells.count > rowCount { cells.removeLast(cells.count - rowCount) }
        while cells.count < rowCount { cells.append([]) }
        for row in cells.indices {
            if cells[row].count > columnCount { cells[row].removeLast(cells[row].count - columnCount) }
            while cells[row].count < columnCount { cells[row].append("") }
        }
        headerRowCount = min(max(0, headerRowCount), rowCount)
        normalizeMerges()
        normalizeHeld()
    }

    /// TM-5: keeps the valid merges that overlap no earlier one, and moves text left in
    /// covered cells into the anchor (TM-2).
    private mutating func normalizeMerges() {
        guard !merges.isEmpty else { return }
        var valid: [NoteTableCellRange] = []
        for merge in merges where isValidMerge(merge) && !valid.contains(where: { $0.intersects(merge) }) {
            valid.append(merge)
        }
        if valid != merges { merges = valid }
        for merge in merges {
            let covered = merge.cells.dropFirst()
            guard covered.contains(where: { !cells[$0.row][$0.column].isEmpty }) else { continue }
            let texts = merge.cells.map { cells[$0.row][$0.column] }.filter { !$0.isEmpty }
            for cell in covered { cells[cell.row][cell.column] = "" }
            cells[merge.firstRow][merge.firstColumn] = texts.joined(separator: "\n")
        }
    }
}
