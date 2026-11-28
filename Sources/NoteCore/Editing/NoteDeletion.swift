/// What a Delete removes (Stage 2b, 2h).
@MainActor
enum NoteDeletion {
    /// The selected present contents that are not pinned and all their descendants
    /// (Stage 3b G-4, L-2), in data order, then the selected connectors and the
    /// connectors attached to those contents, in data order, then the connectors attached
    /// to them that are dangling.
    static func of<ID: Hashable & Sendable>(_ selection: Set<ID>, contents: ContentIndex<ID>, connectors: ConnectorIndex<ID>) -> [ID] {
        var removed = Set<Int>()
        for position in selection.compactMap({ contents.positionByID[$0] }) where !contents.isPinned(position) {
            removed.insert(position)
            removed.formUnion(contents.descendants(of: position))
        }
        let contentPositions = removed.sorted()
        var connectorPositions = Set(selection.compactMap { connectors.positionByID[$0] })
        var dangling: [ID] = []
        var seenDangling = Set<ID>()
        for position in contentPositions {
            let id = contents.ids[position]
            connectorPositions.formUnion(connectors.attached[id] ?? [])
            for connector in connectors.danglingAttached[id] ?? [] where seenDangling.insert(connector).inserted {
                dangling.append(connector)
            }
        }
        return contentPositions.map { contents.ids[$0] } + connectorPositions.sorted().map { connectors.records[$0].id } + dangling
    }
}
