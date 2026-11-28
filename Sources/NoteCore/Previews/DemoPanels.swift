#if DEBUG
import SwiftUI

/// Insert buttons of the toolbar.
struct DemoInsertButtons: View {
    let board: DemoBoard

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DemoKind.allCases) { kind in
                Button {
                    board.add(kind)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: kind.symbol).font(.system(size: 15)).frame(height: 18)
                        Text(kind.label).font(.caption2)
                    }
                    .frame(width: 58)
                    .contentShape(Rectangle())
                }
                .help("Insert \(kind.label.lowercased()) in the middle of the view")
            }
            Divider().frame(height: 28).padding(.horizontal, 4)
            Button {
                board.addCards(1_000)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "square.grid.3x3.fill").font(.system(size: 15)).frame(height: 18)
                    Text("1,000 cards").font(.caption2)
                }
                .frame(width: 66)
                .contentShape(Rectangle())
            }
            .help("Add 1,000 sticky notes to the right of the board to feel scrolling at scale")
        }
        .buttonStyle(.borderless)
    }
}

/// Properties of the selected object; every change is undoable.
struct DemoInspector: View {
    @Bindable var board: DemoBoard

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let selected = board.selectedItems
            let links = board.selectedLinks
            if selected.isEmpty, links.count == 1, let link = links.first {
                header("Connector", symbol: "point.topleft.down.to.point.bottomright.curvepath")
                linkProperties(link)
            } else if selected.count == 1, let item = selected.first {
                header(item.kind.label, symbol: item.kind.symbol)
                properties(item)
                frameRow(item.frame)
            } else if selected.count > 1 {
                header("\(selected.count) objects", symbol: "square.on.square")
                arrangeRow
            } else {
                header("Nothing selected", symbol: "cursorarrow")
                Text("Click an object to see its properties. Drag on empty space to select several.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .padding(16)
        .frame(width: 260, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.background)
    }

    @ViewBuilder
    private func linkProperties(_ link: DemoLink) -> some View {
        Picker("Route", selection: Binding(get: { link.route }, set: { board.setLink(link.id, route: $0, actionName: "Route") })) {
            Text("Straight").tag(NoteConnectorStyle.Route.straight)
            Text("Curved").tag(NoteConnectorStyle.Route.curved)
            Text("Right angle").tag(NoteConnectorStyle.Route.orthogonal)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        if link.route != .curved {
            LabeledContent("Corners") {
                Stepper(
                    link.cornerRadius == 0 ? "Sharp" : "\(Int(link.cornerRadius)) pt",
                    value: Binding(get: { link.cornerRadius }, set: { board.setLink(link.id, cornerRadius: $0, actionName: "Corner Radius") }),
                    in: 0...40, step: 4
                )
            }
        }
        TextField("Label", text: Binding(get: { link.label ?? "" }, set: { board.setLink(link.id, label: .some($0.isEmpty ? nil : $0), actionName: "Label") }))
        Text("\(link.connection.joints.count) joint\(link.connection.joints.count == 1 ? "" : "s"). Drag a square to move a joint, a dot in the middle of a segment to add one; double-click a square to remove it.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Button("Delete", systemImage: "trash", role: .destructive) { board.deleteSelection() }
            .controlSize(.small)
    }

    private func header(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.headline)
    }

    @ViewBuilder
    private func properties(_ item: DemoItem) -> some View {
        tintRow(item)
        if item.kind.hasText || item.kind == .table {
            LabeledContent("Size") {
                Stepper("\(Int(item.fontSize)) pt", value: binding(item, \.fontSize, "Font Size"), in: 9...72)
            }
        }
        if item.kind.hasText {
            Picker("Align", selection: binding(item, \.alignment, "Alignment")) {
                Image(systemName: "text.alignleft").tag(TextAlignment.leading)
                Image(systemName: "text.aligncenter").tag(TextAlignment.center)
                Image(systemName: "text.alignright").tag(TextAlignment.trailing)
            }
            .pickerStyle(.segmented)
            // Segmented, not a pop-up menu: opening a menu crashed inside AppKit in the
            // Xcode preview agent (NSPopupMenuWindow creation, 2026-11-27).
            Picker("Frame", selection: binding(item, \.sizing, "Text Sizing")) {
                Text("Fixed").tag(NoteTextSizing.fixed)
                Text("Fit height").tag(NoteTextSizing.fitHeight)
                Text("Fit text").tag(NoteTextSizing.fitSize)
            }
            .pickerStyle(.segmented)
            Text(sizingHelp(item.sizing)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if item.kind == .table {
            tableRows(item)
        }
        arrangeRow
    }

    private func tintRow(_ item: DemoItem) -> some View {
        HStack(spacing: 6) {
            ForEach(DemoTint.allCases) { tint in
                Button {
                    board.set(item.id, \.tint, to: tint, actionName: "Color")
                } label: {
                    Circle()
                        .fill(item.kind.hasText && item.kind != .sticky ? tint.ink : tint.fill)
                        .overlay { Circle().strokeBorder(.primary.opacity(item.tint == tint ? 0.8 : 0.15), lineWidth: item.tint == tint ? 2 : 1) }
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func tableRows(_ item: DemoItem) -> some View {
        let table = item.table
        LabeledContent("Rows") {
            HStack(spacing: 4) {
                Text("\(table.rowCount)").monospacedDigit()
                Button { board.updateTable(item.id, actionName: "Add Row") { $0.insertRow(at: $0.rowCount) } } label: { Image(systemName: "plus") }
                Button { board.updateTable(item.id, actionName: "Remove Row") { $0.removeRow(at: $0.rowCount - 1) } } label: { Image(systemName: "minus") }
                    .disabled(table.rowCount <= 1)
            }
        }
        LabeledContent("Columns") {
            HStack(spacing: 4) {
                Text("\(table.columnCount)").monospacedDigit()
                Button { board.updateTable(item.id, actionName: "Add Column") { $0.insertColumn(at: $0.columnCount) } } label: { Image(systemName: "plus") }
                Button { board.updateTable(item.id, actionName: "Remove Column") { $0.removeColumn(at: $0.columnCount - 1) } } label: { Image(systemName: "minus") }
                    .disabled(table.columnCount <= 1)
            }
        }
        LabeledContent("Header rows") {
            Stepper("\(table.headerRowCount)", value: Binding(
                get: { table.headerRowCount },
                set: { count in board.updateTable(item.id, actionName: "Header Rows") { $0.headerRowCount = count } }
            ), in: 0...table.rowCount)
        }
        Text("Double-click a cell to edit. Tab / ⇧Tab move across, Return moves down, ⌥Return adds a line, Esc ends.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var arrangeRow: some View {
        HStack {
            Button("Front", systemImage: "square.3.layers.3d.top.filled") { board.bringSelectionToFront() }
            Button("Back", systemImage: "square.3.layers.3d.bottom.filled") { board.sendSelectionToBack() }
        }
        .controlSize(.small)
    }

    private func frameRow(_ frame: CGRect) -> some View {
        Text("x \(Int(frame.minX))  y \(Int(frame.minY))  w \(Int(frame.width))  h \(Int(frame.height))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private func sizingHelp(_ sizing: NoteTextSizing) -> String {
        switch sizing {
        case .fixed: "The frame stays; text wraps and is clipped."
        case .fitHeight: "The width stays; the height follows the text."
        case .fitSize: "The frame follows the text; no wrapping."
        }
    }

    private func binding<Value>(_ item: DemoItem, _ keyPath: ReferenceWritableKeyPath<DemoItem, Value>, _ actionName: String) -> Binding<Value> {
        Binding(get: { item[keyPath: keyPath] }, set: { board.set(item.id, keyPath, to: $0, actionName: actionName) })
    }
}

/// Undo, zoom and the selection look.
struct DemoViewControls: View {
    @Bindable var board: DemoBoard
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        HStack(spacing: 6) {
            Button("Undo", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
                .keyboardShortcut("z", modifiers: .command)
                .help(undoManager?.undoMenuItemTitle ?? "Undo")
            Button("Redo", systemImage: "arrow.uturn.forward") { undoManager?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .help(undoManager?.redoMenuItemTitle ?? "Redo")
            Divider().frame(height: 16)
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { board.zoom(by: 1 / 1.25) }
                .keyboardShortcut("-", modifiers: .command)
            Button { board.actualSize() } label: {
                Text("\(Int((board.viewport.zoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 40)
            }
            .help("Actual size")
            Button("Zoom In", systemImage: "plus.magnifyingglass") { board.zoom(by: 1.25) }
                .keyboardShortcut("=", modifiers: .command)
            Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { board.fit() }
                .keyboardShortcut("0", modifiers: .command)
            Divider().frame(height: 16)
            Picker("Selection look", selection: $board.usesKeynoteLook) {
                Text("Keynote-like").tag(true)
                Text("Standard").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
            .help("The selection is drawn by the app; NoteCore also ships a standard look")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }
}

/// What the board is doing.
struct DemoStatus: View {
    let board: DemoBoard

    var body: some View {
        HStack(spacing: 12) {
            Text(board.interaction ?? board.lastEvent).font(.caption.weight(.medium))
            Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            Text("Double-click empty space to add text · double-click to edit · drag empty space to select · scroll to pan, pinch to zoom")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var summary: String {
        var parts = ["\(board.items.count) objects", "\(board.selection.count) selected"]
        if let editing = board.editing, let item = board.item(editing) {
            parts.append("editing \(item.kind.label.lowercased())")
        }
        return parts.joined(separator: " · ")
    }
}

/// Quick actions above the selection.
struct DemoSelectionBar: View {
    let board: DemoBoard
    let selection: NoteSelectionContext<UUID>

    var body: some View {
        if selection.phase == .idle, board.editing == nil, let bounds = selection.bounds {
            HStack(spacing: 2) {
                Button("Duplicate", systemImage: "plus.square.on.square") { board.duplicateSelection() }
                    .keyboardShortcut("d", modifiers: .command)
                Button("Bring to Front", systemImage: "square.3.layers.3d.top.filled") { board.bringSelectionToFront() }
                Button("Send to Back", systemImage: "square.3.layers.3d.bottom.filled") { board.sendSelectionToBack() }
                Button("Delete", systemImage: "trash", role: .destructive) { board.deleteSelection() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .fixedSize()
            .position(x: bounds.midX, y: max(20, bounds.minY - 26))
        }
    }
}
#endif
