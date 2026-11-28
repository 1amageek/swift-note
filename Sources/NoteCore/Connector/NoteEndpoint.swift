/// One end of a connector.
public struct NoteEndpoint<ID: Hashable & Sendable>: Sendable, Hashable {
    /// The content the end attaches to.
    public var content: ID
    /// A port of the content (`NotePort.top`, a declared port such as
    /// `NoteTable.port(row:side:)`, ...), or nil to attach where the line between the
    /// two contents leaves the content. An unknown port attaches like nil.
    public var port: String?

    public init(_ content: ID, port: String? = nil) {
        self.content = content
        self.port = port
    }
}

extension NoteEndpoint: Codable where ID: Codable {}
