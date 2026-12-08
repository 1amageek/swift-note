import SwiftUI

/// A Keynote-like table content.
///
/// ```swift
/// Note(editing: $editing) {
///     NoteContents(items, frame: \.frame) { item in
///         NoteTable(content: Bindable(item).table)
///     }
///     .editable { $0.isTable }
///     .editsOnTap { $0.isTable }        // a click shows the rows and columns (Stage 3o)
///     .resizeRule { $0.isTable ? .fixed : NoteResizeRule() }
/// }
/// .onNoteEdit { model.apply($0) }   // the table's frame follows its grid via .autoResize
/// ```
///
/// Rows grow to fit their text; the table asks the note for its grid size. While the
/// note edits it, the table takes its own presses (Stage 3o): a click selects a cell, a drag
/// across cells a range, a column name or row number its column or row, and only a double
/// click or double tap edits a cell's text. Tab / Shift-Tab and Return (cell below) edit the
/// next cell, Option-Return breaks a line, and Escape stops editing the text, then the table.
/// Declare tables `editsOnTap` so a click on one shows its rows and columns. The standard UI
/// can merge the selection or unmerge the active cell (Stage 3j); merged cells are part of
/// `NoteTableContent`. The editing UI — how the active cell and the selection are shown and
/// chosen, the border targets — and the keys are the app's to replace (UI-7); the table
/// draws no selection of itself as a content (UI-9).
///
/// Each cell is laid out with TextKit 2, so a table costs more to admit than a simple
/// card. For notes with many tables, `NoteConfiguration(admissionsPerPass: 4)` keeps pan
/// frames within a 120 Hz budget (measured: p95 5.7 ms at 4, 10.4 ms at the default 16).
public struct NoteTable: View {

    @Binding private var content: NoteTableContent
    private let font: Font
    private let style: NoteTableStyle
    private let focus: Binding<NoteTableCell?>?
    private let commands: @MainActor (NoteTextCommand, NoteTableEditingContext) -> Bool
    private let acceptsContents: Bool
    private let editingUI: @MainActor (NoteTableEditingContext) -> AnyView

    @Environment(\.isNoteEditing) private var isEditing

    /// - Parameters:
    ///   - style: the table's look; the app's design.
    ///   - acceptsContents: whether contents the app declares `fillsSlots` can be dropped
    ///     into cells without text (Stage 3k TS-7).
    ///   - focus: the focused cell while the table is edited, for the app to read and set
    ///     (UI-8); nil keeps it inside the table.
    ///   - commands: what the editor's Escape, Tab, Shift-Tab and Return do; return false
    ///     to let the editor handle the key (Escape then ends editing, Tab and Return
    ///     insert). The default is `NoteTable.standardCommands`.
    ///   - editingUI: the UI while the table is edited (UI-7); the default is
    ///     `NoteStandardTableEditing`.
    public init<EditingUI: View>(
        content: Binding<NoteTableContent>,
        font: Font = .body,
        style: NoteTableStyle = .standard,
        acceptsContents: Bool = false,
        focus: Binding<NoteTableCell?>? = nil,
        commands: @escaping @MainActor (NoteTextCommand, NoteTableEditingContext) -> Bool = NoteTable.standardCommands,
        @ViewBuilder editingUI: @escaping @MainActor (NoteTableEditingContext) -> EditingUI
    ) {
        self._content = content
        self.font = font
        self.style = style
        self.focus = focus
        self.acceptsContents = acceptsContents
        self.commands = commands
        self.editingUI = { AnyView(editingUI($0)) }
    }

    /// A table with the standard editing UI.
    public init(
        content: Binding<NoteTableContent>,
        font: Font = .body,
        style: NoteTableStyle = .standard,
        acceptsContents: Bool = false,
        focus: Binding<NoteTableCell?>? = nil,
        commands: @escaping @MainActor (NoteTextCommand, NoteTableEditingContext) -> Bool = NoteTable.standardCommands
    ) {
        let ring = style.activeCellColor
        self.init(content: content, font: font, style: style, acceptsContents: acceptsContents, focus: focus, commands: commands) { context in
            NoteStandardTableEditing(context, ringColor: ring)
        }
    }

    /// Tab edits the next cell, Shift-Tab the previous one, Return the one below, and Escape
    /// stops editing the cell's text, leaving it selected (Stage 3o TT-6).
    public static func standardCommands(_ command: NoteTextCommand, _ context: NoteTableEditingContext) -> Bool {
        switch command {
        case .tab: context.focus(context.next)
        case .backtab: context.focus(context.previous)
        case .newline: context.focus(context.below)
        case .escape: context.endTextEditing()
        }
        return true
    }

    /// A side of a row that connectors attach to.
    public enum PortSide: String, Sendable, Hashable {
        case leading, trailing
    }

    /// The name of the port at the middle of a row's side, declared by every table so
    /// connectors can link rows (`NoteEndpoint(tableID, port: NoteTable.port(row: 2, side: .trailing))`).
    public static func port(row: Int, side: PortSide) -> String {
        "row-\(row)-\(side.rawValue)"
    }

    /// The name of a cell's slot (Stage 3k TS-7), in `NoteParentChange.slot`.
    public static func slot(row: Int, column: Int) -> String {
        "cell-\(row)-\(column)"
    }

    /// The cell a slot of a table names; nil for another name.
    public static func cell(ofSlot name: String) -> NoteTableCell? {
        let parts = name.split(separator: "-")
        guard parts.count == 3, parts[0] == "cell", let row = Int(parts[1]), let column = Int(parts[2]) else { return nil }
        return NoteTableCell(row: row, column: column)
    }

    public var body: some View {
        if isEditing {
            NoteTableEditingView(content: $content, font: font, style: style, acceptsContents: acceptsContents, focus: focus, commands: commands, ui: editingUI)
        } else {
            NoteTableDisplay(content: content, font: font, style: style, acceptsContents: acceptsContents).equatable()
        }
    }
}
