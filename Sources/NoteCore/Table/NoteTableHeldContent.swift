import CoreGraphics

/// A content of the note held by a cell of a table (Stage 3k): the name the app declares
/// the content under (`NoteContents.heldAs`), the cell, and the width over height its cell
/// keeps for it.
public struct NoteTableHeldContent: Sendable, Hashable, Codable {
    public internal(set) var name: String
    /// The holding cell: a merge's anchor or an unmerged cell.
    public internal(set) var cell: NoteTableCell
    public internal(set) var aspectRatio: CGFloat

    private enum CodingKeys: String, CodingKey { case name, row, column, aspectRatio }

    init(name: String, cell: NoteTableCell, aspectRatio: CGFloat) {
        self.name = name
        self.cell = cell
        self.aspectRatio = aspectRatio
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        cell = NoteTableCell(
            row: try container.decode(Int.self, forKey: .row),
            column: try container.decode(Int.self, forKey: .column)
        )
        aspectRatio = try container.decode(CGFloat.self, forKey: .aspectRatio)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(cell.row, forKey: .row)
        try container.encode(cell.column, forKey: .column)
        try container.encode(aspectRatio, forKey: .aspectRatio)
    }
}
