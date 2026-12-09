import SwiftUI

/// The editing state of `NoteTable` (Stage 3i UI-6, UI-7, Stage 3o): the active cell, what is
/// selected, whether the active cell's text is edited (its TextKit 2 editor), the layout, the
/// grid size request and the row ports. It builds a `NoteTableEditingContext` and shows the
/// table's editing UI with it.
struct NoteTableEditingView: View {
    private typealias SelectionTarget = NoteTableEditingContext.SelectionTarget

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
    @Environment(\.noteEditingStartTapCount) private var startTapCount
    @Environment(\.notePressCount) private var pressCount
    @Environment(\.noteReturnKeys) private var returnKeys
    @Environment(\.noteEndEditing) private var endEditing
    @Environment(\.noteViewportZoom) private var zoom
    @State private var localFocus: NoteTableCell?
    /// What the person selected, and the focus it was selected with: a cell, row or column
    /// selection holds only while the focus stays there, so a focus the app moves through its
    /// binding collapses it (TE-3). An extent has no focus of its own: a drag moves the focus
    /// and sets the extent in one event, and the extent is from whatever cell is focused.
    @State private var selectionTarget: (target: SelectionTarget, focus: NoteTableCell?)?
    /// Whether the active cell's text is edited (Stage 3o TT-3): only a double click or
    /// `editText` starts it; selecting ends it.
    @State private var isEditingText = false

    private var focused: NoteTableCell? { focus?.wrappedValue ?? localFocus }

    /// Focuses a cell; ordinary focus moves collapse the selection to it.
    private func setFocus(_ cell: NoteTableCell, selection: SelectionTarget? = nil) {
        selectionTarget = selection.map { ($0, cell) }
        if let focus { focus.wrappedValue = cell } else { localFocus = cell }
    }

    private func select(_ target: SelectionTarget, in layout: NoteTableLayout, focused cell: NoteTableCell) {
        // TT-4: selecting is not editing text.
        isEditingText = false
        let preferred: NoteTableCell
        let selection: SelectionTarget?
        switch target {
        case .cell(let cell):
            preferred = cell
            selection = nil
        case .extent:
            // A drag can move focus and set its extent in the same event.
            selectionTarget = (target, nil)
            return
        case .row(let row):
            preferred = NoteTableCell(row: row, column: cell.column)
            selection = target
        case .column(let column):
            preferred = NoteTableCell(row: cell.row, column: column)
            selection = target
        case .table:
            preferred = cell
            selection = target
        case .nothing:
            selectionTarget = (target, cell)
            return
        }
        let anchor = layout.range(of: preferred).anchor
        // TS-8: a holding cell can be selected while text focus stays where it is.
        if layout.held[anchor] == nil {
            setFocus(anchor, selection: selection)
        } else {
            selectionTarget = (target, cell)
        }
    }

    var body: some View {
        let layout = NoteTableLayout(content: content, font: font, style: style, fontContext: fontContext, scheme: colorScheme)
        let rows = layout.rowHeights.count
        let columns = layout.columnWidths.count
        // TE-1: a focus on a covered cell means its merge's anchor.
        // TS-8: a focus on a holding cell means the next one that takes text.
        let wanted = (focused ?? NoteTableCell(row: 0, column: 0)).clamped(rows: rows, columns: columns)
        let cell = layout.focusable(wanted) ?? layout.range(of: wanted).anchor
        // A selection made with another focus is stale: the app moved the focus.
        let current = selectionTarget.flatMap { $0.focus == nil || $0.focus == cell ? $0.target : nil }
        let resolved = (current ?? .cell(cell)).resolve(in: layout, focused: cell)
        ui(context(layout: layout, cell: cell, selection: resolved?.range, kind: resolved?.kind, editsText: isEditingText))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear {
                // TT-5: only a double click starts editing the text.
                let editsText = (startTapCount ?? 0) >= 2
                // UI-8: the app's focus wins; otherwise the cell under the double click or tap.
                if focused == nil {
                    let start = startPoint.map { layout.cell(at: $0) } ?? NoteTableCell(row: 0, column: 0)
                    // Stage 3r TN-1, TN-2: a double click selects the cell it edits; a tap or the
                    // app's start makes the cell active and selects nothing in the table.
                    setFocus(layout.focusable(start) ?? start, selection: editsText ? nil : .nothing)
                }
                isEditingText = editsText
            }
            .onChange(of: isEditingText) { _, editsText in
                // TT-6: without a cell editor the table's keys are the note's (Escape).
                if !editsText { returnKeys?() }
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

    private func context(
        layout: NoteTableLayout, cell: NoteTableCell, selection: NoteTableCellRange?, kind: NoteTableEditingContext.SelectionKind?,
        editsText: Bool
    ) -> NoteTableEditingContext {
        let scheme = colorScheme
        let endEditing = endEditing
        let pressCount = pressCount
        // TP-8: drawn at its size on the screen and placed at 1 / zoom, so the note's zoom
        // shows the drawing pixel for pixel instead of stretching one made at the table's size.
        let scale = max(zoom, 0.01)
        let size = layout.size
        let table = AnyView(
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                layout.draw(in: &context, scheme: scheme, skipping: editsText ? cell : nil, showsHeld: true)
            }
            .frame(width: size.width * scale, height: size.height * scale)
            .scaleEffect(1 / scale, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        )
        // Built twice: the editor's commands need the context they are part of.
        func make(editor: AnyView) -> NoteTableEditingContext {
            NoteTableEditingContext(
                layout: layout,
                focused: cell,
                selection: selection,
                selectionKind: kind,
                isEditingText: editsText,
                table: table,
                editor: editor,
                pressCount: { pressCount?() ?? 1 },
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
                        isEditingText = false
                        if content.merge(range) { setFocus(range.anchor) }
                    case .unmerge(let cell):
                        isEditingText = false
                        content.unmerge(containing: cell)
                        selectionTarget = nil
                    }
                },
                selectionHandler: { target in select(target, in: layout, focused: cell) },
                textHandler: { target in
                    // TT-3: a cell's text is edited where it can take text (TS-8).
                    guard let target else { isEditingText = false; return }
                    guard let editable = layout.focusable(target) else { return }
                    setFocus(editable)
                    isEditingText = true
                }
            )
        }
        let base = make(editor: AnyView(EmptyView()))
        // TT-3: no editor while no text is edited.
        guard editsText else { return base }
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
