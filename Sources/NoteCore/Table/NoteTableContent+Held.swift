import CoreGraphics

/// Contents of the note held by cells (Stage 3k TS).
extension NoteTableContent {

    /// The content a cell holds; for a covered cell, its merge's.
    public func heldContent(at cell: NoteTableCell) -> NoteTableHeldContent? {
        guard !held.isEmpty else { return nil }
        let anchor = anchor(of: cell)
        return held.first { $0.cell == anchor }
    }

    /// The cell holding `name`.
    public func cell(holding name: String) -> NoteTableCell? {
        held.first { $0.name == name }?.cell
    }

    /// Whether a cell can hold a content: inside the table, without text, holding nothing.
    public func canHold(at cell: NoteTableCell) -> Bool {
        guard cell.row >= 0, cell.row < rowCount, cell.column >= 0, cell.column < columnCount else { return false }
        let anchor = anchor(of: cell)
        return self[anchor.row, anchor.column].isEmpty && heldContent(at: anchor) == nil
    }

    /// Makes a cell hold the content named `name`, with room for `aspectRatio` (width over
    /// height) at the column's width. Returns false, changing nothing, when the cell cannot
    /// hold one, the name is already held or the ratio is not a positive number (TS-1).
    @discardableResult
    public mutating func hold(_ name: String, at cell: NoteTableCell, aspectRatio: CGFloat) -> Bool {
        normalize()
        guard canHold(at: cell), self.cell(holding: name) == nil, Self.isValid(aspectRatio: aspectRatio) else { return false }
        held.append(NoteTableHeldContent(name: name, cell: anchor(of: cell), aspectRatio: aspectRatio))
        return true
    }

    /// Stops holding `name`; returns the cell that held it.
    @discardableResult
    public mutating func release(_ name: String) -> NoteTableCell? {
        guard let index = held.firstIndex(where: { $0.name == name }) else { return nil }
        return held.remove(at: index).cell
    }

    /// Changes the room kept for a held content; false when it is not held or the ratio is
    /// not a positive number.
    @discardableResult
    public mutating func setAspectRatio(_ aspectRatio: CGFloat, of name: String) -> Bool {
        guard Self.isValid(aspectRatio: aspectRatio), let index = held.firstIndex(where: { $0.name == name }) else { return false }
        held[index].aspectRatio = aspectRatio
        return true
    }

    static func isValid(aspectRatio: CGFloat) -> Bool {
        aspectRatio.isFinite && aspectRatio > 0
    }

    /// TS-3: the cells of held contents after a change of the table's shape; nil releases.
    mutating func moveHeld(_ move: (NoteTableCell) -> NoteTableCell?) {
        guard !held.isEmpty else { return }
        held = held.compactMap { item in
            guard let cell = move(item.cell) else { return nil }
            return NoteTableHeldContent(name: item.name, cell: cell, aspectRatio: item.aspectRatio)
        }
    }

    /// TS-6.
    mutating func normalizeHeld() {
        guard !held.isEmpty else { return }
        var names = Set<String>()
        var cells = Set<NoteTableCell>()
        let valid = held.compactMap { item -> NoteTableHeldContent? in
            guard item.cell.row >= 0, item.cell.row < rowCount, item.cell.column >= 0, item.cell.column < columnCount,
                  Self.isValid(aspectRatio: item.aspectRatio) else { return nil }
            let anchor = anchor(of: item.cell)
            guard self[anchor.row, anchor.column].isEmpty, !names.contains(item.name), !cells.contains(anchor) else { return nil }
            names.insert(item.name)
            cells.insert(anchor)
            return NoteTableHeldContent(name: item.name, cell: anchor, aspectRatio: item.aspectRatio)
        }
        if valid != held { held = valid }
    }
}
