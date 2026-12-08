import SwiftUI

/// The standard editing UI of `NoteTable` (Stage 3i UI-6, Stage 3o TT-7), built only on
/// `NoteTableEditingContext`, after Keynote: the table, a ring around the active cell, the
/// editor over its text while it is edited, a tap that selects the cell under it (a double
/// tap edits its text), 8-point drag targets on the column and row borders, and outside the
/// table a bar of column names above, a bar of row numbers to the leading side (a click
/// selects that column or row), a grip at their corner that moves the table, and − / +
/// buttons after the last column and below the last row that remove the last one or add
/// one. A drag across cells selects a range, tinted; a button below the trailing corner
/// merges it, or unmerges the active merged cell (Stage 3j TE-5). Only a double tap edits
/// text: selecting never does.
public struct NoteStandardTableEditing: View {
    let context: NoteTableEditingContext
    let ringColor: Color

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
        let selected = context.rect(of: context.selection)
        ZStack(alignment: .topLeading) {
            context.table
                .overlay(alignment: .topLeading) {
                    if showsSelectionFill {
                        Rectangle()
                            .fill(ringColor.opacity(0.12))
                            .frame(width: selected.width, height: selected.height)
                            .offset(x: selected.minX, y: selected.minY)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topLeading) {
                    Rectangle()
                        .strokeBorder(ringColor, lineWidth: 2)
                        .frame(width: context.cellRect(focused).width - 2, height: context.cellRect(focused).height - 2)
                        .offset(x: context.cellRect(focused).minX + 1, y: context.cellRect(focused).minY + 1)
                        .allowsHitTesting(false)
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
        case .row, .column: true
        case .cell, .range: context.selection != context.range(of: context.focused)
        }
    }

    private func isColumnSelected(_ column: Int) -> Bool {
        if case .row = context.selectionKind { return false }
        return (context.selection.firstColumn...context.selection.lastColumn).contains(column)
    }

    private func isRowSelected(_ row: Int) -> Bool {
        if case .column = context.selectionKind { return false }
        return (context.selection.firstRow...context.selection.lastRow).contains(row)
    }

    // MARK: - Headers and structure (Keynote-like)

    static let bar: CGFloat = 14
    static let gap: CGFloat = 4

    @ViewBuilder
    private var headers: some View {
        let bar = Self.bar, gap = Self.gap
        let size = context.size
        let widths = context.columnWidths, heights = context.rowHeights
        let edgesX = [0] + context.columnEdges, edgesY = [0] + context.rowEdges
        // Column names above the table.
        ForEach(widths.indices, id: \.self) { column in
            Self.header(NoteTableEditingContext.columnName(column), isSelected: isColumnSelected(column))
                .frame(width: widths[column], height: bar)
                .offset(x: edgesX[column], y: -(bar + gap))
                .onTapGesture { context.selectColumn(column) }
        }
        // Row numbers to the leading side.
        ForEach(heights.indices, id: \.self) { row in
            Self.header(NoteTableEditingContext.rowName(row), isSelected: isRowSelected(row))
                .frame(width: bar, height: heights[row])
                .offset(x: -(bar + gap), y: edgesY[row])
                .onTapGesture { context.selectRow(row) }
        }
        // The corner: a grip that moves the table (TT-7, the note's drag region T-5); a drag
        // on the cells selects them.
        Circle()
            .strokeBorder(ringColor, lineWidth: 1.5)
            .background(Circle().fill(ringColor.opacity(0.15)))
            .frame(width: bar, height: bar)
            .contentShape(Rectangle())
            .noteDragRegion()
            .offset(x: -(bar + gap), y: -(bar + gap))
        // Columns: remove the last, add one after it.
        Self.stepper(
            remove: { context.removeColumn(context.columns - 1) }, add: { context.insertColumn(at: context.columns) },
            color: ringColor, canRemove: context.columns > 1
        )
        .offset(x: size.width + gap, y: -(bar + gap))
        // Rows: remove the last, add one below it.
        Self.stepper(
            remove: { context.removeRow(context.rows - 1) }, add: { context.insertRow(at: context.rows) },
            color: ringColor, canRemove: context.rows > 1
        )
        .offset(x: -(bar + gap), y: size.height + gap)
        // Merge the selection, or unmerge the focused merged cell.
        if context.canMergeSelection {
            Self.textButton("Merge", color: ringColor) { context.mergeSelection() }
                .offset(x: size.width + gap, y: size.height + gap)
        } else if context.canUnmerge {
            Self.textButton("Unmerge", color: ringColor) { context.unmerge() }
                .offset(x: size.width + gap, y: size.height + gap)
        }
    }

    private static func textButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 5)
                .frame(height: bar)
        }
        .buttonStyle(.plain)
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(color)
        .background(Capsule().strokeBorder(color, lineWidth: 1))
        .fixedSize()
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

    private static func header(_ title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isSelected ? Color.secondary.opacity(0.25) : Color.secondary.opacity(0.08))
            .overlay { Rectangle().strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5) }
            .contentShape(Rectangle())
    }

    private static func stepper(remove: @escaping () -> Void, add: @escaping () -> Void, color: Color, canRemove: Bool) -> some View {
        HStack(spacing: 2) {
            Button(action: remove) { Text("−").frame(width: bar, height: bar) }
                .disabled(!canRemove)
            Button(action: add) { Text("+").frame(width: bar, height: bar) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(color)
        .background(Capsule().strokeBorder(color, lineWidth: 1))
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
