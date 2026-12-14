import CoreGraphics

/// A move's identity for the drag layer (Stage 3s DL-2): its lifted contents and their frames
/// at the press. The layer reports the key it shows; the Canvas leaves those contents to it
/// only while the key is the current move's.
struct DragLiftKey<ID: Hashable & Sendable>: Equatable {
    let ids: [ID]
    let frames: [CGRect]
}

/// The contents a move lifts above the app's views and where they start (Stage 3s DL-1). The
/// surface and the drag layer both build it with `of(_:index:drawnByLiveView:)`, so they
/// cannot disagree on what is lifted.
struct DragLiftPlan<ID: Hashable & Sendable> {
    let key: DragLiftKey<ID>
    /// The lifted contents at their frames at the press, in data order.
    let entries: [(id: ID, frame: CGRect)]
    /// The bounds of the lifted contents at the press, rotated ones included.
    let bounds: CGRect
    /// How far the move has taken them.
    let translation: CGSize

    var ids: Set<ID> { Set(key.ids) }

    /// The plan of `mode`: nil unless it is a move with a content to lift. A move holding a
    /// content declared behind the connectors is not lifted (Z-3); a content drawn by its live
    /// view stays with its row (L-2).
    @MainActor
    static func of(
        _ mode: InteractionMachine<ID>.Mode, index: ContentIndex<ID>, drawnByLiveView: (ID) -> Bool
    ) -> DragLiftPlan? {
        guard case .drag(let drag) = mode else { return nil }
        var entries: [(id: ID, frame: CGRect)] = []
        var bounds = CGRect.null
        for entry in drag.start {
            guard let position = index.positionByID[entry.id] else { continue }
            if index.isBehindConnectors(position) { return nil }
            if drawnByLiveView(entry.id) { continue }
            entries.append(entry)
            bounds = bounds.union(RotatedFrame(entry.frame, angle: index.rotation(position)).bounds)
        }
        guard !entries.isEmpty else { return nil }
        return DragLiftPlan(
            key: DragLiftKey(ids: entries.map(\.id), frames: entries.map(\.frame)),
            entries: entries, bounds: bounds, translation: drag.translation
        )
    }
}
