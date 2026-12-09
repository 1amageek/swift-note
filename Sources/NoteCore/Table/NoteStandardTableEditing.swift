import SwiftUI

/// The standard editing UI of `NoteTable` (Stage 3i UI-6, Stage 3o TT-7), built only on
/// `NoteTableEditingContext`, after Keynote: the table, a ring around the active cell, the
/// editor over its text while it is edited, a tap that selects the cell under it (a double
/// tap edits its text), 8-point drag targets on the column and row borders, and outside the
/// table a bar of column names above, a bar of row numbers to the leading side (a click
/// selects that column or row), a corner where they meet that selects the table on a tap
/// and moves it on a drag, and − / + buttons that remove the last column or row or add one:
/// the column's side by side to the right of the column bar, the row's one above the other
/// below the row bar (Stage 3p). The controls keep their size on the screen at any zoom (TP-4). A drag across cells selects a range, tinted; a button below the trailing corner
/// merges it, or unmerges the active merged cell (Stage 3j TE-5). Only a double tap edits
/// text: selecting never does. A table a click entered shows nothing selected: no ring, no
/// tint, no name selected (Stage 3r TN-5).
public struct NoteStandardTableEditing: View {
    let context: NoteTableEditingContext
    let ringColor: Color
    @Environment(\.noteViewportZoom) private var zoom

    /// Size of the column or row whose border is being dragged, at the drag's start,
    /// with the drag's start point: a drag cancelled without `onEnded` never lends its
    /// start to the next one.
    @State private var borderStart: (press: CGPoint, size: CGFloat)?

    private static let space = "NoteStandardTableEditing"

    /// - Parameter ringColor: the focus ring's color (`NoteTableStyle.activeCellColor`
    ///   by default in `NoteTable`).
    public init(_ context: NoteTableEditingContext, ringColor: Color = .accentColor) {
        self.context = context
        self.ringColor = ringColor
    }

    public var body: some View {
        let focused = context.focused
        let textRect = context.textRect(focused)
        ZStack(alignment: .topLeading) {
            context.table
                .overlay(alignment: .topLeading) {
                    if showsSelectionFill, let selection = context.selection {
                        let selected = context.rect(of: selection)
                        Rectangle()
                            .fill(ringColor.opacity(0.12))
                            .frame(width: selected.width, height: selected.height)
                            .offset(x: selected.minX, y: selected.minY)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if Self.showsRing(context.selectionKind) {
                        Rectangle()
                            .strokeBorder(ringColor, lineWidth: 2)
                            .frame(width: context.cellRect(focused).width - 2, height: context.cellRect(focused).height - 2)
                            .offset(x: context.cellRect(focused).minX + 1, y: context.cellRect(focused).minY + 1)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .gesture(selectionDrag.exclusively(before: SpatialTapGesture().onEnded { value in
                    let cell = context.cell(at: value.location)
                    // TT-2: the system's count tells a double tap, also the second press of a
                    // double click whose first press selected the table.
                    if context.pressCount >= 2 {
                        context.editText(cell)
                    } else {
                        context.selectCell(cell)
                    }
                }))
            context.editor
                .frame(width: textRect.width, height: textRect.height)
                .offset(x: textRect.minX, y: textRect.minY)
            borders
        }
        .coordinateSpace(.named(Self.space))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
            // Each control is offset from the table's top-leading corner.
            ZStack(alignment: .topLeading) { headers }
        }
    }

    private var showsSelectionFill: Bool {
        switch context.selectionKind {
        case nil: false
        case .row, .column, .table: true
        case .cell, .range: context.selection != context.range(of: context.focused)
        }
    }

    /// The ring marks the active cell while a cell, a range, a row or a column is selected:
    /// not while nothing is, nor the whole table (Stage 3r TN-5).
    static func showsRing(_ kind: NoteTableEditingContext.SelectionKind?) -> Bool {
        switch kind {
        case nil, .table: false
        case .cell, .range, .row, .column: true
        }
    }

    private func isColumnSelected(_ column: Int) -> Bool {
        guard let selection = context.selection else { return false }
        if case .table = context.selectionKind { return true }
        if case .row = context.selectionKind { return false }
        return (selection.firstColumn...selection.lastColumn).contains(column)
    }

    private func isRowSelected(_ row: Int) -> Bool {
        guard let selection = context.selection else { return false }
        if case .table = context.selectionKind { return true }
        if case .column = context.selectionKind { return false }
        return (selection.firstRow...selection.lastRow).contains(row)
    }

    // MARK: - Headers and structure (Keynote-like)

    /// The controls' sizes in the table's space: points on the screen at the zoom (TP-4).
    struct Metrics {
        /// The one thickness of every control: the bars, the corner, each − / + button.
        let control: CGFloat
        let gap: CGFloat
        let font: CGFloat
        /// The bars' cell borders: half a point on the screen.
        let hairline: CGFloat
        /// The note's zoom, which enlarges everything in the table's space.
        let zoom: CGFloat

        /// Sizes on the screen: every control, the space from the table, the names' type.
        static let screen = (control: CGFloat(28), gap: CGFloat(6), font: CGFloat(12))

        init(zoom: CGFloat) {
            self.zoom = max(zoom, 0.01)
            let scale = 1 / self.zoom
            control = Self.screen.control * scale
            gap = Self.screen.gap * scale
            font = Self.screen.font * scale
            hairline = 0.5 * scale
        }
    }

    @ViewBuilder
    private var headers: some View {
        let metrics = Metrics(zoom: zoom)
        let control = metrics.control, gap = metrics.gap
        let size = context.size
        let widths = context.columnWidths, heights = context.rowHeights
        let edgesX = [0] + context.columnEdges, edgesY = [0] + context.rowEdges
        let isTableSelected = context.selectionKind == .table
        // Column names above the table and row numbers to its leading side, gray cells (TP-7);
        // a name selects its column or row.
        ForEach(widths.indices, id: \.self) { column in
            Self.header(NoteTableEditingContext.columnName(column), isSelected: isColumnSelected(column), metrics: metrics)
                .frame(width: widths[column], height: control)
                .offset(x: edgesX[column], y: -(control + gap))
                .onTapGesture { context.selectColumn(column) }
        }
        ForEach(heights.indices, id: \.self) { row in
            Self.header(NoteTableEditingContext.rowName(row), isSelected: isRowSelected(row), metrics: metrics)
                .frame(width: control, height: heights[row])
                .offset(x: -(control + gap), y: edgesY[row])
                .onTapGesture { context.selectRow(row) }
        }
        // The corner where the bars meet: a tap selects the table (TP-5), a drag moves it
        // (TT-7, the note's drag region T-5); tinted while the table is selected.
        Image(systemName: "tablecells")
            .font(.system(size: metrics.font, weight: .semibold))
            .foregroundStyle(isTableSelected ? Color.white : ringColor)
            .frame(width: control, height: control)
            .glassEffect(isTableSelected ? .regular.tint(ringColor).interactive() : .regular.interactive(), in: Circle())
            .contentShape(Circle())
            .noteDragRegion(onTap: { context.selectTable() })
            .offset(x: -(control + gap), y: -(control + gap))
        // Columns: remove the last, add one after it; on the column bar's line (TP-6).
        Self.stepper(
            remove: { context.removeColumn(context.columns - 1) }, add: { context.insertColumn(at: context.columns) },
            color: ringColor, canRemove: context.columns > 1, axis: .horizontal, metrics: metrics
        )
        .offset(x: size.width + gap, y: -(control + gap))
        // Rows: remove the last, add one below it; in the row bar's column (TP-6).
        Self.stepper(
            remove: { context.removeRow(context.rows - 1) }, add: { context.insertRow(at: context.rows) },
            color: ringColor, canRemove: context.rows > 1, axis: .vertical, metrics: metrics
        )
        .offset(x: -(control + gap), y: size.height + gap)
        // Merge the selection, or unmerge the focused merged cell.
        if context.canMergeSelection {
            Self.textButton("Merge", color: ringColor, metrics: metrics) { context.mergeSelection() }
                .offset(x: size.width + gap, y: size.height + gap)
        } else if context.canUnmerge {
            Self.textButton("Unmerge", color: ringColor, metrics: metrics) { context.unmerge() }
                .offset(x: size.width + gap, y: size.height + gap)
        }
    }

    /// Laid out at its size on the screen and shown at 1 / zoom from its top-leading corner (TP-8).
    private static func textButton(_ title: String, color: Color, metrics: Metrics, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, Metrics.screen.font)
                .frame(height: Metrics.screen.control)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .font(.system(size: Metrics.screen.font, weight: .semibold))
        .foregroundStyle(color)
        .glassEffect(.regular.interactive(), in: Capsule())
        .fixedSize()
        .scaleEffect(1 / metrics.zoom, anchor: .topLeading)
        .frame(width: 0, height: 0, alignment: .topLeading)
    }

    /// Text in a control (TP-8): laid out at its type size on the screen and shown at 1 / zoom, so
    /// the note's zoom shows it pixel for pixel; text laid out at the zoomed-down size is drawn
    /// small and then enlarged, blurred.
    private static func screenText(_ title: String, metrics: Metrics) -> some View {
        Text(title)
            .font(.system(size: Metrics.screen.font))
            .fixedSize()
            .scaleEffect(1 / metrics.zoom)
    }

    /// A drag across cells: focuses the cell where it starts and extends the selection to
    /// the cell under it.
    private var selectionDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let start = context.cell(at: value.startLocation)
                if context.range(of: start) != context.range(of: context.focused) {
                    context.focus(start)
                }
                context.extendSelection(to: context.cell(at: value.location))
            }
    }

    /// A name in a bar: a gray cell, darker while its column or row is selected (TP-7).
    private static func header(_ title: String, isSelected: Bool, metrics: Metrics) -> some View {
        // The name is an overlay, so its screen-sized layout never sizes the cell.
        Rectangle()
            .fill(isSelected ? Color.secondary.opacity(0.25) : Color.secondary.opacity(0.08))
            .overlay { screenText(title, metrics: metrics).foregroundStyle(.secondary) }
            .overlay { Rectangle().strokeBorder(Color.secondary.opacity(0.35), lineWidth: metrics.hairline) }
            .contentShape(Rectangle())
    }

    /// − and + in one glass capsule, as thick as the bars (TP-4, TP-7).
    private static func stepper(
        remove: @escaping () -> Void, add: @escaping () -> Void, color: Color, canRemove: Bool,
        axis: Axis, metrics: Metrics
    ) -> some View {
        let buttons = Group {
            Button(action: remove) {
                Image(systemName: "minus").frame(width: metrics.control, height: metrics.control).contentShape(Rectangle())
            }
            .disabled(!canRemove)
            Button(action: add) {
                Image(systemName: "plus").frame(width: metrics.control, height: metrics.control).contentShape(Rectangle())
            }
        }
        return Group {
            if axis == .vertical {
                VStack(spacing: 0) { buttons }
            } else {
                HStack(spacing: 0) { buttons }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: metrics.font, weight: .semibold))
        .foregroundStyle(color)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    /// Thin drag targets on the right border of every column and the bottom border of
    /// every row. The coordinate space is the table's, which does not move while a border
    /// is dragged.
    @ViewBuilder
    private var borders: some View {
        let size = context.size
        ForEach(Array(context.columnEdges.enumerated()), id: \.offset) { column, x in
            Color.clear
                .frame(width: 8, height: size.height)
                .contentShape(Rectangle())
                .position(x: x, y: size.height / 2)
                #if os(macOS)
                .pointerStyle(.columnResize)
                #endif
                .gesture(borderDrag(current: context.columnWidths.indices.contains(column) ? context.columnWidths[column] : nil) { start, translation in
                    context.setColumnWidth(column, to: start + translation.width)
                })
        }
        ForEach(Array(context.rowEdges.enumerated()), id: \.offset) { row, y in
            Color.clear
                .frame(width: size.width, height: 8)
                .contentShape(Rectangle())
                .position(x: size.width / 2, y: y)
                #if os(macOS)
                .pointerStyle(.rowResize)
                #endif
                .gesture(borderDrag(current: context.rowHeights.indices.contains(row) ? context.rowHeights[row] : nil) { start, translation in
                    context.setRowHeight(row, to: start + translation.height)
                })
        }
    }

    /// A drag that starts from the dragged column's or row's drawn size, so a row taller
    /// than its minimum does not jump, and applies the translation to it.
    private func borderDrag(current: CGFloat?, apply: @escaping (CGFloat, CGSize) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard let current else { return }
                let start = borderStart.flatMap { $0.press == value.startLocation ? $0.size : nil } ?? current
                borderStart = (value.startLocation, start)
                apply(start, value.translation)
            }
            .onEnded { _ in borderStart = nil }
    }
}
