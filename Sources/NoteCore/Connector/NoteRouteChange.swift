/// The joints of one connector before and after an edit.
public struct NoteRouteChange<ID: Hashable & Sendable>: Sendable, Hashable {
    public let id: ID
    public let before: [NoteJoint]
    public let after: [NoteJoint]

    public init(id: ID, before: [NoteJoint], after: [NoteJoint]) {
        self.id = id
        self.before = before
        self.after = after
    }
}
