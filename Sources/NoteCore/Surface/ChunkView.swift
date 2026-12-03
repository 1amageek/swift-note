import SwiftUI

/// A content of a chunk: its ID, its offset in its collection and its frame relative to
/// the chunk's top-left corner.
struct ChunkEntry<ID: Hashable & Sendable>: Identifiable, Equatable {
    let id: ID
    let dataOffset: Int
    let frame: CGRect
    /// Rotation in radians about the frame's center (Stage 3b RT-2).
    var rotation: CGFloat = 0
}

/// What every chunk view of one pass needs besides its entries.
struct ChunkContext<ID: Hashable & Sendable> {
    let indexRevision: Int
    /// Receives size requests of contents through `noteFitContent`.
    let reportFit: @MainActor @Sendable (ID, CGSize) -> Void
    /// Receives port declarations of contents through `noteContentPorts`.
    let declarePorts: @MainActor @Sendable (ID, [NotePort], CGSize) -> Void
    /// Receives slot declarations of contents through `noteContentSlots`.
    let declareSlots: @MainActor @Sendable (ID, [NoteSlot], CGSize) -> Void
    /// Identity of the note the fit actions report to.
    let fitOwner: ObjectIdentifier
    let selection: SelectionMirror<ID>
    let live: LiveCoordinator
}

/// One chunk symbol: contents of one collection laid out at their frames relative to the
/// chunk's top-left corner. Typed by the collection (Stage 3a), so its content views are
/// not type-erased; the chunk is erased once when the surface lists its symbols.
///
/// Equality lets SwiftUI skip a chunk whose entries are unchanged while the surface is
/// re-evaluated for a viewport change. The declaration cannot be compared; it only changes
/// when `Note` receives new app inputs, which always advances `indexRevision`, so
/// comparing the revision covers it.
struct ChunkView<Data: RandomAccessCollection, Content: View>: View, Equatable
where Data.Element: Identifiable, Data.Element.ID: Sendable {

    typealias ID = Data.Element.ID

    let entries: [ChunkEntry<ID>]
    let size: CGSize
    let declaration: NoteContents<Data, Content>
    let context: ChunkContext<ID>

    nonisolated static func == (lhs: ChunkView, rhs: ChunkView) -> Bool {
        lhs.context.indexRevision == rhs.context.indexRevision && lhs.size == rhs.size && lhs.entries == rhs.entries
    }

    static func fitAction(
        owner: ObjectIdentifier,
        id: ID,
        reportFit: @escaping @MainActor @Sendable (ID, CGSize) -> Void
    ) -> NoteFitAction {
        NoteFitAction(owner: owner, id: id) { size in reportFit(id, size) }
    }

    static func portsAction(
        owner: ObjectIdentifier,
        id: ID,
        declare: @escaping @MainActor @Sendable (ID, [NotePort], CGSize) -> Void
    ) -> NotePortsAction {
        NotePortsAction(owner: owner, id: id) { ports, size in declare(id, ports, size) }
    }

    static func slotsAction(
        owner: ObjectIdentifier,
        id: ID,
        declare: @escaping @MainActor @Sendable (ID, [NoteSlot], CGSize) -> Void
    ) -> NoteSlotsAction {
        NoteSlotsAction(owner: owner, id: id) { slots, size in declare(id, slots, size) }
    }

    var body: some View {
        let data = declaration.data
        ZStack(alignment: .topLeading) {
            ForEach(entries) { entry in
                SelectionScope(
                    id: entry.id,
                    mirror: context.selection,
                    content: declaration.content(data[data.index(data.startIndex, offsetBy: entry.dataOffset)])
                )
                    .environment(\.noteFitContent, Self.fitAction(owner: context.fitOwner, id: entry.id, reportFit: context.reportFit))
                    .environment(\.noteContentPorts, Self.portsAction(owner: context.fitOwner, id: entry.id, declare: context.declarePorts))
                    .environment(\.noteContentSlots, Self.slotsAction(owner: context.fitOwner, id: entry.id, declare: context.declareSlots))
                    .environment(\.noteLiveHost, LiveHost(id: AnyHashable(entry.id), size: entry.frame.size, phase: .rasterize, coordinator: context.live))
                    .frame(width: entry.frame.width, height: entry.frame.height)
                    .rotationEffect(.radians(entry.rotation))
                    .offset(x: entry.frame.minX, y: entry.frame.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}
