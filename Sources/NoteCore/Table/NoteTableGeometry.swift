import CoreGraphics
import SwiftUI

/// Where a table's cells are, without a view (Stage 3k): for an app that places a content
/// in a cell before the table is drawn, or that finds the cell under a drop. Coordinates
/// are the table's, at its content's size; fonts are resolved in the default environment.
@MainActor
public struct NoteTableGeometry {
    private let layout: NoteTableLayout

    init(layout: NoteTableLayout) {
        self.layout = layout
    }

    public var size: CGSize { layout.size }
    public var rowHeights: [CGFloat] { layout.rowHeights }
    /// A cell's rectangle; for any cell of a merge, the merged rectangle.
    public func cellRect(_ cell: NoteTableCell) -> CGRect { layout.cellRect(cell) }
    /// Where the cell's text is, or the content it holds.
    public func contentRect(_ cell: NoteTableCell) -> CGRect {
        layout.held[layout.range(of: cell).anchor] == nil ? layout.textRect(cell) : layout.heldRect(cell)
    }
    /// The cell under a point; a merge's anchor. nil outside the table.
    public func cell(at point: CGPoint) -> NoteTableCell? {
        CGRect(origin: .zero, size: layout.size).contains(point) ? layout.cell(at: point) : nil
    }
}

extension NoteTableContent {
    /// The table's geometry with the font and style given to `NoteTable`.
    @MainActor
    public func geometry(font: Font = .body, style: NoteTableStyle = .standard) -> NoteTableGeometry {
        NoteTableGeometry(layout: NoteTableLayout(
            content: self, font: font, style: style, fontContext: EnvironmentValues().fontResolutionContext, scheme: .light
        ))
    }
}
