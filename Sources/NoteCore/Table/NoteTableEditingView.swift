import SwiftUI

/// The editing state of `NoteTable` (Stage 3i UI-6, UI-7): the focused cell, its TextKit 2
/// editor, the layout, the grid size request and the row ports. It builds a
/// `NoteTableEditingContext` and shows the table's editing UI with it.
struct NoteTableEditingView: View {
    @Binding var content: NoteTableContent
    let font: Font
    let style: NoteTableStyle
    let acceptsContents: Bool
    /// The app's focus binding, or nil to keep the focus here (UI-8).
    let focus: Binding<NoteTableCell?>?
    let commands: @MainActor (NoteTextCommand, NoteTableEditingContext) -> Bool
    let ui: @MainActor (NoteTableEditingContext) -> AnyView

    @Environment(\.fontResolutionContext) private var fontContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteFitContent) private var fit
    @Environment(\.noteContentPorts) private var declarePorts
    @Environment(\.noteContentSlots) private var declareSlots
    @Environment(\.noteEditingStartPoint) private var startPoint
    @Environment(\.noteEndEditing) private var endEditing
    @State private var localFocus: NoteTableCell?
    /// The other corner of the selection; nil selects the focused cell (Stage 3j TE-3).
    @State private var extent: NoteTableCell?

    private var focused: NoteTableCell? { focus?.wrappedValue ?? localFocus }

    /// Focuses a cell and collapses the selection to it.
    private func setFocus(_ cell: NoteTableCell) {
        extent = nil
        if let focus { focus.wrappedValue = cell } else { localFocus = cell }
    }

    var body: some View {
        let layout = NoteTableLayout(content: content, font: font, style: style, fontContext: fontContext, scheme: colorScheme)
        let rows = layout.rowHeights.count
        let columns = layout.columnWidths.count
        // TE-1: a focus on a covered cell means its merge's anchor.
        // TS-8: a focus on a holding cell means the next one that takes text.
        let wanted = (focused ?? NoteTableCell(row: 0, column: 0)).clamped(rows: rows, columns: columns)
        let cell = layout.focusable(wanted) ?? layout.range(of: wanted).anchor
        let selection = extent.map { layout.expanded(NoteTableCellRange(cell, $0.clamped(rows: rows, columns: columns))) }
            ?? layout.range(of: cell)
        ui(context(layout: layout, cell: cell, selection: selection))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear {
                // UI-8: the app's focus wins; otherwise the cell under the double click.
                if focused == nil {
                    let start = startPoint.map { layout.cell(at: $0) } ?? NoteTableCell(row: 0, column: 0)
                    setFocus(layout.focusable(start) ?? start)
                }
            }
            .onDisappear {
                // UI-8: the binding is the focused cell while the table is edited.
                focus?.wrappedValue = nil
            }
            .onChange(of: layout.size, initial: true) { _, size in
                fit?(size)
            }
            .onChange(of: layout.rowEdges + [layout.size.width], initial: true) {
                declarePorts?(layout.rowPorts, size: layout.size)
            }
            .onChange(of: layout.slotDeclaration(acceptsContents: acceptsContents), initial: true) { _, declaration in
                declareSlots?(declaration.slots, size: declaration.size)
            }
    }

    private func context(layout: NoteTableLayout, cell: NoteTableCell, selection: NoteTableCellRange) -> NoteTableEditingContext {
        let scheme = colorScheme
        let endEditing = endEditing
        // Built twice: the editor's commands need the context they are part of.
        func make(editor: AnyView) -> NoteTableEditingContext {
            NoteTableEditingContext(
                layout: layout,
                focused: cell,
                selection: selection,
                table: AnyView(Canvas { context, _ in layout.draw(in: &context, scheme: scheme, skipping: cell, showsHeld: true) }),
                editor: editor,
                // TS-8: a click on a holding cell keeps the focus where it is.
                focusHandler: { if layout.held[$0] == nil { setFocus($0) } },
                columnHandler: { column, width in
                    guard content.columnWidths.indices.contains(column), width.isFinite else { return }
                    content.columnWidths[column] = max(NoteTableEditingContext.minimumColumnWidth, width)
                },
                rowHandler: { row, height in
                    guard content.minimumRowHeights.indices.contains(row), height.isFinite else { return }
                    content.minimumRowHeights[row] = max(NoteTableEditingContext.minimumRowHeight, height)
                },
                endHandler: { endEditing?() },
                structureHandler: { change in
                    switch change {
                    case .insertRow(let index): content.insertRow(at: index)
                    case .removeRow(let index): content.removeRow(at: index)
                    case .insertColumn(let index): content.insertColumn(at: index)
                    case .removeColumn(let index): content.removeColumn(at: index)
                    case .merge(let range):
                        if content.merge(range) { setFocus(range.anchor) }
                    case .unmerge(let cell):
                        content.unmerge(containing: cell)
                        extent = nil
                    }
                },
                // The focus may have changed in the same gesture event, so the extent is
                // kept as given; an extent on the focused cell selects that cell.
                extentHandler: { target in
                    extent = target
                }
            )
        }
        let base = make(editor: AnyView(EmptyView()))
        let commands = commands
        let editor = NoteTextEditor(
            text: Binding(get: { content[cell.row, cell.column] }, set: { content[cell.row, cell.column] = $0 }),
            style: NoteTextStyle(
                font: cell.row < content.headerRowCount ? (style.headerFont ?? font.bold()) : font,
                color: style.textColor, alignment: .leading, insets: EdgeInsets(), prompt: "", sizing: .fixed
            ),
            onCommand: { command in commands(command, base) }
        )
        // The table requests its own size from the grid; a cell does not.
        .environment(\.noteFitContent, nil)
        // A new editor when the focused cell or its merge changes: it takes the keyboard
        // focus, also after Merge or Unmerge (whose button took it) on the same anchor.
        .id(layout.range(of: cell))
        return make(editor: AnyView(editor))
    }
}
