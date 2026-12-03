import SwiftUI

/// How a table looks. NoteCore lays the table out and edits it; the app decides its
/// appearance with this value.
public struct NoteTableStyle: Sendable, Hashable {
    public var gridColor: Color
    public var gridLineWidth: CGFloat
    /// Fill of the whole table, under the header fill; nil for none.
    public var background: Color?
    /// Fill of the header rows; nil for none.
    public var headerBackground: Color?
    /// Font of header cells; nil uses the table font in bold.
    public var headerFont: Font?
    /// Text color; nil uses the label color.
    public var textColor: Color?
    /// Space between a cell's border and its text, horizontally and vertically.
    public var cellPadding: CGSize
    /// Space between a cell's border and the content it holds (Stage 3k).
    public var heldContentPadding: CGSize
    /// The corner radius the app draws held contents with: an edited table, drawn above
    /// them, leaves that shape unpainted (Stage 3k TS-8). The note does not clip them.
    public var heldContentCornerRadius: CGFloat
    /// Outline of the cell being edited.
    public var activeCellColor: Color

    public init(
        gridColor: Color = .secondary.opacity(0.6),
        gridLineWidth: CGFloat = 0.5,
        background: Color? = nil,
        headerBackground: Color? = .secondary.opacity(0.15),
        headerFont: Font? = nil,
        textColor: Color? = nil,
        cellPadding: CGSize = CGSize(width: 6, height: 4),
        heldContentPadding: CGSize = .zero,
        heldContentCornerRadius: CGFloat = 0,
        activeCellColor: Color = .accentColor
    ) {
        self.gridColor = gridColor
        self.gridLineWidth = gridLineWidth
        self.background = background
        self.headerBackground = headerBackground
        self.headerFont = headerFont
        self.textColor = textColor
        self.cellPadding = cellPadding
        self.heldContentPadding = heldContentPadding
        self.heldContentCornerRadius = heldContentCornerRadius
        self.activeCellColor = activeCellColor
    }

    public static let standard = NoteTableStyle()
}
