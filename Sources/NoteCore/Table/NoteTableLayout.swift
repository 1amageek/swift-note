import SwiftUI

/// TextKit 2 layout of a table: row heights from cell text, cell rectangles, and drawing.
@MainActor
final class NoteTableLayout {

    let rowHeights: [CGFloat]
    let style: NoteTableStyle
    let columnWidths: [CGFloat]
    let headerRowCount: Int
    /// The normalized merges (Stage 3j).
    let merges: [NoteTableCellRange]
    /// Contents held by cells (Stage 3k).
    let held: [NoteTableCell: NoteTableHeldContent]
    /// Anchors and unmerged cells without text or a held content (TS-7).
    let vacant: [NoteTableCell]
    /// Text layouts of anchors and unmerged cells; nil for covered and holding cells.
    private let texts: [[NoteTextLayout?]]

    /// Lays out the table at its content's size, or filling `size`: column widths
    /// proportional to the content's, row heights proportional to the rows' natural
    /// heights but never shorter than their text (T-R1, T-R2).
    init(
        content: NoteTableContent,
        font: Font,
        style: NoteTableStyle = .standard,
        fitting size: CGSize? = nil,
        fontContext: Font.Context,
        scheme: ColorScheme
    ) {
        var content = content
        content.normalize()
        self.style = style
        let padding = style.cellPadding
        let body = NoteTextLayout.platformFont(font, in: fontContext)
        let header = NoteTextLayout.platformFont(style.headerFont ?? font.bold(), in: fontContext)
        let color = NoteTextLayout.color(style.textColor, secondary: false, scheme: scheme)

        let totalWidth = content.columnWidths.reduce(0, +)
        var widths = content.columnWidths
        if let size, size.width > 0, totalWidth > 0 {
            widths = content.columnWidths.map { $0 * size.width / totalWidth }
        }
        let merges = content.merges
        let held = Dictionary(content.held.map { ($0.cell, $0) }, uniquingKeysWith: { first, _ in first })
        var vacant: [NoteTableCell] = []
        var texts: [[NoteTextLayout?]] = []
        var needs: [CGFloat] = []
        var naturals: [CGFloat] = []
        // Height a merge spanning several rows needs, by merge (TL-2).
        var spanNeeds: [(range: NoteTableCellRange, need: CGFloat)] = []
        for row in 0..<content.rowCount {
            var rowTexts: [NoteTextLayout?] = []
            var need: CGFloat = 0
            for column in 0..<content.columnCount {
                let cell = NoteTableCell(row: row, column: column)
                let range = content.range(of: cell)
                guard range.anchor == cell else {
                    rowTexts.append(nil)
                    continue
                }
                // An empty cell still needs one line of height; a merged cell wraps to
                // its merged width (TL-1).
                let string = content[row, column]
                let width = widths[range.firstColumn...range.lastColumn].reduce(0, +)
                if let item = held[cell] {
                    // TS-5: the height its ratio gives at the width inside its padding.
                    let heldPadding = style.heldContentPadding
                    let cellNeed = max(1, width - heldPadding.width * 2) / item.aspectRatio + heldPadding.height * 2
                    if range.rowCount == 1 {
                        need = max(need, cellNeed)
                    } else {
                        spanNeeds.append((range, cellNeed.rounded(.up)))
                    }
                    rowTexts.append(nil)
                    continue
                }
                if string.isEmpty { vacant.append(cell) }
                let layout = NoteTextLayout(
                    text: string.isEmpty ? " " : string,
                    font: row < content.headerRowCount ? header : body,
                    color: color,
                    width: max(1, width - padding.width * 2)
                )
                let cellNeed = layout.usedSize.height + padding.height * 2
                if range.rowCount == 1 {
                    need = max(need, cellNeed)
                } else {
                    spanNeeds.append((range, cellNeed.rounded(.up)))
                }
                rowTexts.append(layout)
            }
            texts.append(rowTexts)
            let roundedNeed = need.rounded(.up)
            needs.append(roundedNeed)
            naturals.append(max(content.minimumRowHeights[row], roundedNeed))
        }
        Self.growSpans(&naturals, for: spanNeeds)
        var heights = naturals
        let naturalHeight = naturals.reduce(0, +)
        if let size, size.height > 0, naturalHeight > 0 {
            let factor = size.height / naturalHeight
            heights = zip(naturals, needs).map { natural, need in max(need, natural * factor) }
            Self.growSpans(&heights, for: spanNeeds)
        }
        self.texts = texts
        self.held = held
        self.vacant = vacant
        self.rowHeights = heights
        self.columnWidths = widths
        self.headerRowCount = content.headerRowCount
        self.merges = merges
    }

    /// TL-2: a merge spanning rows that needs more than they have grows its last row.
    private static func growSpans(_ heights: inout [CGFloat], for spanNeeds: [(range: NoteTableCellRange, need: CGFloat)]) {
        for (range, need) in spanNeeds.sorted(by: { $0.range.lastRow < $1.range.lastRow }) {
            let total = heights[range.firstRow...range.lastRow].reduce(0, +)
            if total < need { heights[range.lastRow] += need - total }
        }
    }

    /// The merge or the single cell containing `cell`.
    func range(of cell: NoteTableCell) -> NoteTableCellRange {
        merges.first { $0.contains(cell) } ?? NoteTableCellRange(cell)
    }

    // MARK: - Navigation over merged cells (Stage 3j TE-2, TE-3)

    /// The next cell in reading order that holds text (an anchor or an unmerged cell),
    /// wrapping; the cell's own anchor when it is the only one.
    func next(after cell: NoteTableCell) -> NoteTableCell {
        step(from: cell) { $0.next(rows: rowHeights.count, columns: columnWidths.count) }
    }

    /// The previous such cell in reading order, wrapping.
    func previous(before cell: NoteTableCell) -> NoteTableCell {
        step(from: cell) { $0.previous(rows: rowHeights.count, columns: columnWidths.count) }
    }

    /// The cell under the cell's merge (or the cell), in the cell's column; the cell's
    /// own anchor in the last row.
    func below(_ cell: NoteTableCell) -> NoteTableCell {
        let start = range(of: cell).anchor
        var current = range(of: cell)
        while current.lastRow + 1 < rowHeights.count {
            current = range(of: NoteTableCell(row: current.lastRow + 1, column: cell.column))
            // TS-8: a holding cell takes no focus.
            if held[current.anchor] == nil { return current.anchor }
        }
        return start
    }

    /// The cell that takes the focus meant for `cell`: its anchor, or the next one when it
    /// holds a content (TS-8); nil when every cell holds one.
    func focusable(_ cell: NoteTableCell) -> NoteTableCell? {
        let anchor = range(of: cell).anchor
        guard held[anchor] != nil else { return anchor }
        let next = next(after: anchor)
        return held[next] == nil ? next : nil
    }

    /// What the table declares: its slots and the size they are at (both matter: a column
    /// without slots changes only the size).
    struct SlotDeclaration: Equatable {
        let slots: [NoteSlot]
        let size: CGSize
    }

    func slotDeclaration(acceptsContents: Bool) -> SlotDeclaration {
        SlotDeclaration(slots: slots(acceptsContents: acceptsContents), size: size)
    }

    /// The table's slots (TS-7): its holding cells and, when it accepts contents, its
    /// vacant cells.
    func slots(acceptsContents: Bool) -> [NoteSlot] {
        var slots = held.values.sorted { ($0.cell.row, $0.cell.column) < ($1.cell.row, $1.cell.column) }.map { item in
            NoteSlot(name: NoteTable.slot(row: item.cell.row, column: item.cell.column), frame: heldRect(item.cell), holds: item.name)
        }
        if acceptsContents {
            slots += vacant.map { NoteSlot(name: NoteTable.slot(row: $0.row, column: $0.column), frame: cellRect($0), accepts: true) }
        }
        return slots
    }

    private func step(from cell: NoteTableCell, _ advance: (NoteTableCell) -> NoteTableCell) -> NoteTableCell {
        let start = range(of: cell).anchor
        var candidate = start
        for _ in 0..<(rowHeights.count * columnWidths.count) {
            candidate = advance(candidate)
            if candidate != start, range(of: candidate).anchor == candidate, held[candidate] == nil { return candidate }
        }
        return start
    }

    /// `range` grown until no merge crosses its border (TE-3).
    func expanded(_ range: NoteTableCellRange) -> NoteTableCellRange {
        var result = range
        var changed = true
        while changed {
            changed = false
            for merge in merges where merge.intersects(result) && !result.contains(merge) {
                result = result.union(merge)
                changed = true
            }
        }
        return result
    }

    var size: CGSize {
        CGSize(width: columnWidths.reduce(0, +), height: rowHeights.reduce(0, +))
    }

    /// The cell's rectangle; for a merged cell (any of its cells) the merged one (TL-4).
    func cellRect(_ cell: NoteTableCell) -> CGRect {
        rect(of: range(of: cell))
    }

    /// The rectangle of a range of cells.
    func rect(of range: NoteTableCellRange) -> CGRect {
        let x = columnWidths.prefix(range.firstColumn).reduce(0, +)
        let y = rowHeights.prefix(range.firstRow).reduce(0, +)
        return CGRect(
            x: x, y: y,
            width: columnWidths[range.firstColumn...range.lastColumn].reduce(0, +),
            height: rowHeights[range.firstRow...range.lastRow].reduce(0, +)
        )
    }

    /// The text area of a cell: its rectangle inset by the padding.
    func textRect(_ cell: NoteTableCell) -> CGRect {
        cellRect(cell).insetBy(dx: style.cellPadding.width, dy: style.cellPadding.height)
    }

    /// Where a holding cell's content is: its rectangle inside the held content's padding.
    func heldRect(_ cell: NoteTableCell) -> CGRect {
        cellRect(cell).insetBy(dx: style.heldContentPadding.width, dy: style.heldContentPadding.height)
    }

    /// The cell containing a point, clamped into the table; in a merged cell its anchor
    /// (TL-4).
    func cell(at point: CGPoint) -> NoteTableCell {
        range(of: gridCell(at: point)).anchor
    }

    /// The grid cell containing a point, clamped into the table, ignoring merges.
    func gridCell(at point: CGPoint) -> NoteTableCell {
        var row = 0, y: CGFloat = 0
        while row < rowHeights.count - 1, point.y >= y + rowHeights[row] { y += rowHeights[row]; row += 1 }
        var column = 0, x: CGFloat = 0
        while column < columnWidths.count - 1, point.x >= x + columnWidths[column] { x += columnWidths[column]; column += 1 }
        return NoteTableCell(row: row, column: column)
    }

    /// The ports of every row's two sides, in table coordinates.
    var rowPorts: [NotePort] {
        var ports: [NotePort] = []
        var y: CGFloat = 0
        let width = size.width
        for (row, height) in rowHeights.enumerated() {
            let middle = y + height / 2
            ports.append(NotePort(NoteTable.port(row: row, side: .leading), position: CGPoint(x: 0, y: middle), direction: .leading))
            ports.append(NotePort(NoteTable.port(row: row, side: .trailing), position: CGPoint(x: width, y: middle), direction: .trailing))
            y += height
        }
        return ports
    }

    /// Right edges of the columns and bottom edges of the rows, in table coordinates.
    var columnEdges: [CGFloat] {
        var edges: [CGFloat] = []
        var x: CGFloat = 0
        for width in columnWidths { x += width; edges.append(x) }
        return edges
    }

    var rowEdges: [CGFloat] {
        var edges: [CGFloat] = []
        var y: CGFloat = 0
        for height in rowHeights { y += height; edges.append(y) }
        return edges
    }

    /// Draws backgrounds, grid lines and every cell's text except `skipping`.
    /// - Parameter showsHeld: leaves the holding cells unpainted inside their padding, for a
    ///   table drawn above the contents it holds (TS-8).
    func draw(in context: inout GraphicsContext, scheme: ColorScheme, skipping skipped: NoteTableCell? = nil, showsHeld: Bool = false) {
        let bounds = CGRect(origin: .zero, size: size)
        let windows = showsHeld ? held.keys.map(heldRect) : []
        func fill(_ rect: CGRect, _ color: Color) {
            var path = Path(rect)
            for window in windows where rect.intersects(window) {
                path.addRoundedRect(
                    in: window.intersection(rect),
                    cornerSize: CGSize(width: style.heldContentCornerRadius, height: style.heldContentCornerRadius), style: .continuous
                )
            }
            context.fill(path, with: .color(color), style: FillStyle(eoFill: true))
        }
        if let background = style.background {
            fill(bounds, background)
        }
        if headerRowCount > 0, let headerBackground = style.headerBackground {
            let headerHeight = rowHeights.prefix(headerRowCount).reduce(0, +)
            fill(CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight), headerBackground)
        }
        var grid = Path()
        for segment in gridSegments {
            grid.move(to: segment.start); grid.addLine(to: segment.end)
        }
        grid.addRect(bounds.insetBy(dx: 0.25, dy: 0.25))
        if style.gridLineWidth > 0 {
            context.stroke(grid, with: .color(style.gridColor), lineWidth: style.gridLineWidth)
        }
        for row in texts.indices {
            for column in texts[row].indices {
                let cell = NoteTableCell(row: row, column: column)
                guard cell != skipped, let text = texts[row][column] else { continue }
                let origin = textRect(cell).origin
                context.withCGContext { cg in
                    cg.translateBy(x: origin.x, y: origin.y)
                    text.draw(in: cg)
                }
            }
        }
    }

    /// The interior grid lines, without the parts inside merged cells (TL-3): each row
    /// border and column border, split where a merge crosses it.
    var gridSegments: [(start: CGPoint, end: CGPoint)] {
        var segments: [(start: CGPoint, end: CGPoint)] = []
        let rowEdges = self.rowEdges, columnEdges = self.columnEdges
        let xs = [0] + columnEdges, ys = [0] + rowEdges
        // The border below row r, across column c, is inside a merge spanning r and r + 1.
        for row in rowEdges.indices.dropLast() {
            var start: Int?
            for column in 0...columnWidths.count {
                let open = column < columnWidths.count
                    && !merges.contains { $0.firstRow <= row && $0.lastRow > row && $0.firstColumn <= column && $0.lastColumn >= column }
                if open, start == nil { start = column }
                if !open, let first = start {
                    segments.append((CGPoint(x: xs[first], y: ys[row + 1]), CGPoint(x: xs[column], y: ys[row + 1])))
                    start = nil
                }
            }
        }
        for column in columnEdges.indices.dropLast() {
            var start: Int?
            for row in 0...rowHeights.count {
                let open = row < rowHeights.count
                    && !merges.contains { $0.firstColumn <= column && $0.lastColumn > column && $0.firstRow <= row && $0.lastRow >= row }
                if open, start == nil { start = row }
                if !open, let first = start {
                    segments.append((CGPoint(x: xs[column + 1], y: ys[first]), CGPoint(x: xs[column + 1], y: ys[row])))
                    start = nil
                }
            }
        }
        return segments
    }
}
