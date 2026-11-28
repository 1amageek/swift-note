/// A connector as the note reads it from the app's data.
struct ConnectorRecord<ID: Hashable & Sendable>: Sendable {
    let id: ID
    let connection: NoteConnection<ID>
    let style: NoteConnectorStyle
}
