import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3k S: the slot rules over the index.
@Suite("Slot placement")
@MainActor
struct SlotPlacementTests {

    private struct Item: Identifiable {
        let id: String
        var frame: CGRect
        var parent: String?
        var angle = Angle.zero
        var isLocked = false
    }

    private func make(_ items: [Item], slots: [NoteSlot], size: CGSize = CGSize(width: 100, height: 100)) -> (ContentIndex<String>, SlotRegistry<String>) {
        let contents = NoteContents(items, frame: \.frame) { _ in EmptyView() }
            .parent(\.parent).rotation(\.angle).locked { $0.isLocked }
            .heldAs { (item: Item) -> String? in item.parent == nil ? nil : item.id }
        let index = ContentIndex<String>(cellSize: 512)
        index.sync([CollectionSource(contents)], cellSize: 512)
        let registry = SlotRegistry<String>()
        _ = registry.declare("host", slots: slots, size: size)
        return (index, registry)
    }

    private let host = Item(id: "host", frame: CGRect(x: 0, y: 0, width: 200, height: 200))
    private let free = Item(id: "free", frame: CGRect(x: 10, y: 10, width: 20, height: 20))

    private func land(_ items: [Item], _ slots: [NoteSlot], taken: Set<SlotPlacement.Landing<String>> = []) -> SlotPlacement.Landing<String>? {
        let (index, registry) = make(items, slots: slots)
        return SlotPlacement.landing("free", frame: free.frame, moving: ["free"], taken: taken, index: index, slots: registry)
    }

    @Test("A slot scales with its content, accepts only when it says so, and takes one content (S-1, S-4)")
    func landing() {
        let rect = CGRect(x: 0, y: 0, width: 20, height: 20)
        // Declared at 100 points, drawn at 200: the slot is 40 wide.
        let open = NoteSlot(name: "s", frame: rect, accepts: true)
        let landing = land([host, free], [open])
        #expect(landing?.content == "host" && landing?.slot == "s" && landing?.frame == CGRect(x: 0, y: 0, width: 40, height: 40))
        #expect(land([host, free], [NoteSlot(name: "s", frame: rect)]) == nil)
        #expect(land([host, free], [open], taken: landing.map { [$0] } ?? []) == nil)
    }

    @Test("A slot that holds a present child takes none; without the child it does (S-4)")
    func occupied() {
        let slot = NoteSlot(name: "s", frame: CGRect(x: 0, y: 0, width: 20, height: 20), holds: "kid", accepts: true)
        let kid = Item(id: "kid", frame: CGRect(x: 500, y: 500, width: 10, height: 10), parent: "host")
        #expect(land([host, kid, free], [slot]) == nil)
        #expect(land([host, free], [slot])?.slot == "s")
    }

    @Test("A locked or rotated content offers no slot (S-2, S-4)")
    func unavailable() {
        let open = NoteSlot(name: "s", frame: CGRect(x: 0, y: 0, width: 20, height: 20), accepts: true)
        var locked = host
        locked.isLocked = true
        #expect(land([locked, free], [open]) == nil)
        var rotated = host
        rotated.angle = .degrees(30)
        #expect(land([rotated, free], [open]) == nil)
    }

    @Test("Held contents need their slots' frames; a name not held, or no parent, needs none (S-2)")
    func frames() {
        let slots = [NoteSlot(name: "s", frame: CGRect(x: 10, y: 10, width: 20, height: 20), holds: "kid")]
        let kid = Item(id: "kid", frame: CGRect(x: 500, y: 500, width: 10, height: 10), parent: "host")
        let other = Item(id: "other", frame: CGRect(x: 600, y: 500, width: 10, height: 10), parent: "host")
        // Slots declared at another size than the frame are not its places.
        let (staleIndex, stale) = make([host, kid], slots: slots)
        #expect(SlotPlacement.frames(index: staleIndex, slots: stale).isEmpty)
        let (index, registry) = make([host, kid, other, free], slots: slots, size: CGSize(width: 200, height: 200))
        let needed = SlotPlacement.frames(index: index, slots: registry)
        #expect(needed.map(\.id) == ["kid"] && needed.first?.needed == CGRect(x: 10, y: 10, width: 20, height: 20))
        registry.prune { _ in false }
        #expect(SlotPlacement.frames(index: index, slots: registry).isEmpty)
    }
}
