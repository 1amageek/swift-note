import SwiftUI

/// TextKit 2 layout of a table: row heights from cell text, cell rectangles, and drawing.
@MainActor
final class NoteTableLayout {

    let rowHeights: [CGFloat]
    let style: NoteTableStyle
    let columnWidths: [CGFloat]
    let headerRowCount: Int
    private let texts: [[NoteTextLayout]]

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
        var texts: [[NoteTextLayout]] = []
        var needs: [CGFloat] = []
        var naturals: [CGFloat] = []
        for row in 0..<content.rowCount {
            var rowTexts: [NoteTextLayout] = []
            var need: CGFloat = 0
            for column in 0..<content.columnCount {
                // An empty cell still needs one line of height.
                let string = content[row, column]
                let layout = NoteTextLayout(
                    text: string.isEmpty ? " " : string,
                    font: row < content.headerRowCount ? header : body,
                    color: color,
                    width: max(1, widths[column] - padding.width * 2)
                )
                need = max(need, layout.usedSize.height + padding.height * 2)
                rowTexts.append(layout)
            }
            texts.append(rowTexts)
            let roundedNeed = need.rounded(.up)
            needs.append(roundedNeed)
            naturals.append(max(content.minimumRowHeights[row], roundedNeed))
        }
        var heights = naturals
        let naturalHeight = naturals.reduce(0, +)
        if let size, size.height > 0, naturalHeight > 0 {
            let factor = size.height / naturalHeight
            heights = zip(naturals, needs).map { natural, need in max(need, natural * factor) }
        }
        self.texts = texts
        self.rowHeights = heights
        self.columnWidths = widths
        self.headerRowCount = content.headerRowCount
    }

    var size: CGSize {
        CGSize(width: columnWidths.reduce(0, +), height: rowHeights.reduce(0, +))
    }

    func cellRect(_ cell: NoteTableCell) -> CGRect {
        let x = columnWidths.prefix(cell.column).reduce(0, +)
        let y = rowHeights.prefix(cell.row).reduce(0, +)
        return CGRect(x: x, y: y, width: columnWidths[cell.column], height: rowHeights[cell.row])
    }

    /// The text area of a cell: its rectangle inset by the padding.
    func textRect(_ cell: NoteTableCell) -> CGRect {
        cellRect(cell).insetBy(dx: style.cellPadding.width, dy: style.cellPadding.height)
    }

    /// The cell containing a point, clamped into the table.
    func cell(at point: CGPoint) -> NoteTableCell {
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
    func draw(in context: inout GraphicsContext, scheme: ColorScheme, skipping skipped: NoteTableCell? = nil) {
        let bounds = CGRect(origin: .zero, size: size)
        if let background = style.background {
            context.fill(Path(bounds), with: .color(background))
        }
        if headerRowCount > 0, let headerBackground = style.headerBackground {
            let headerHeight = rowHeights.prefix(headerRowCount).reduce(0, +)
            context.fill(Path(CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight)), with: .color(headerBackground))
        }
        var grid = Path()
        var y: CGFloat = 0
        for height in rowHeights.dropLast() {
            y += height
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: bounds.width, y: y))
        }
        var x: CGFloat = 0
        for width in columnWidths.dropLast() {
            x += width
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: bounds.height))
        }
        grid.addRect(bounds.insetBy(dx: 0.25, dy: 0.25))
        if style.gridLineWidth > 0 {
            context.stroke(grid, with: .color(style.gridColor), lineWidth: style.gridLineWidth)
        }
        for row in texts.indices {
            for column in texts[row].indices {
                let cell = NoteTableCell(row: row, column: column)
                guard cell != skipped else { continue }
                let origin = textRect(cell).origin
                context.withCGContext { cg in
                    cg.translateBy(x: origin.x, y: origin.y)
                    texts[row][column].draw(in: cg)
                }
            }
        }
    }
}
