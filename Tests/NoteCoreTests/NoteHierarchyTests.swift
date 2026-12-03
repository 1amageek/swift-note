import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3b index rules: hierarchy (G-1, G-5), lock (L-1, L-2), rotation geometry (RT-1,
/// RT-3, RT-4, RT-6, RT-8) and snapping (SN-1).
@Suite("Note hierarchy, lock, rotation and snap")
@MainActor
struct NoteHierarchyTests {

    struct Item: Identifiable {
        let id: String
        var frame: CGRect
        var parent: String?
        var isLocked = false
        var isGroup = false
        var angle: Angle = .zero
    }

    static func index(_ items: [Item]) -> ContentIndex<String> {
        var declaration = NoteDeclaration<String>()
        NoteContents(items, frame: \.frame) { _ in EmptyView() }
            .parent(\.parent)
            .locked(\.isLocked)
            .container(\.isGroup)
            .rotation(\.angle)
            ._declare(into: &declaration)
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        return index
    }

    static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 20, _ h: CGFloat = 20) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    @Test("Missing parents and cycles are ignored and reported; the rest is a forest (G-1)")
    func forest() {
        let index = Self.index([
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
            Item(id: "b", frame: Self.rect(40, 10), parent: "a"),
            Item(id: "x", frame: Self.rect(300, 0), parent: "missing"),
            Item(id: "p", frame: Self.rect(300, 100), parent: "q"),
            Item(id: "q", frame: Self.rect(330, 100), parent: "p"),
        ])
        #expect(Set(index.issues) == [.missingParent("x"), .parentCycle("p"), .parentCycle("q")])
        let g = index.positionByID["g"]!, a = index.positionByID["a"]!, b = index.positionByID["b"]!
        #expect(index.parent(a) == g && index.parent(b) == a)
        #expect(index.parent(index.positionByID["x"]!) == nil && index.parent(index.positionByID["p"]!) == nil)
        #expect(index.descendants(of: g) == [a, b])
        #expect(index.ancestors(of: b) == [a, g])
    }

    @Test("A locked container locks its members; a container with a locked member is pinned (L-1, L-2)")
    func locks() {
        let index = Self.index([
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isLocked: true, isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
            Item(id: "h", frame: Self.rect(300, 0, 200, 200), isGroup: true),
            Item(id: "b", frame: Self.rect(310, 10), parent: "h", isLocked: true),
            Item(id: "c", frame: Self.rect(350, 10), parent: "h"),
        ])
        func at(_ id: String) -> Int { index.positionByID[id]! }
        #expect(index.isEffectivelyLocked(at("a")), "inside a locked container")
        #expect(index.isPinned(at("h")) && !index.isEffectivelyLocked(at("h")), "holds a locked member")
        #expect(!index.isPinned(at("c")))
        #expect(NoteHierarchy.moveSet(["g", "h", "c"], index: index).map(\.id) == ["c"], "only what is not pinned moves")
    }

    @Test("A resized container is drawn below its members: the resize layer holds it, then its descendants in data order")
    func resizeKeepsMembersAbove() {
        let index = Self.index([
            Item(id: "x", frame: Self.rect(400, 0)),
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
            Item(id: "inner", frame: Self.rect(40, 40, 100, 100), parent: "g", isGroup: true),
            Item(id: "b", frame: Self.rect(50, 50), parent: "inner"),
        ])
        let resized = Self.rect(0, 0, 260, 240)
        let set = NoteHierarchy.resizeSet("g", frame: resized, index: index)
        #expect(set.map(\.id) == ["g", "a", "inner", "b"])
        #expect(set[0].frame == resized, "the container at its resized frame")
        #expect(set[1].frame == Self.rect(10, 10) && set[3].frame == Self.rect(50, 50), "members at their frames")
        #expect(NoteHierarchy.resizeSet("a", frame: Self.rect(10, 10, 30, 30), index: index).map(\.id) == ["a"], "a leaf alone")
    }

    @Test("A press hits a member before its container, whatever the order (G-5)")
    func childBeforeContainer() {
        let index = Self.index([
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
        ])
        #expect(index.topmostPosition(at: CGPoint(x: 15, y: 15)) == index.positionByID["a"])
        #expect(index.topmostPosition(at: CGPoint(x: 150, y: 150)) == index.positionByID["g"])
    }

    @Test("A drag moves the selection and its descendants; a drop lands in the innermost container that may take it (G-2, G-3)")
    func dragAndDrop() {
        let index = Self.index([
            Item(id: "outer", frame: Self.rect(0, 0, 300, 300), isGroup: true),
            Item(id: "inner", frame: Self.rect(20, 20, 150, 150), parent: "outer", isGroup: true),
            Item(id: "a", frame: Self.rect(30, 30), parent: "inner"),
            Item(id: "locked", frame: Self.rect(400, 0, 100, 100), isLocked: true, isGroup: true),
            Item(id: "free", frame: Self.rect(600, 0)),
        ])
        let start = NoteHierarchy.moveSet(["inner"], index: index)
        #expect(start.map(\.id) == ["inner", "a"])
        let hierarchy = NoteHierarchy.hierarchy(start, index: index)
        #expect(hierarchy.roots == ["inner"] && hierarchy.parents == ["inner": "outer", "a": "inner"])
        let moving = Set(start.map(\.id))
        #expect(NoteHierarchy.dropTarget("free", frame: Self.rect(40, 40), moving: [], index: index) == "inner", "the innermost")
        #expect(NoteHierarchy.dropTarget("inner", frame: Self.rect(200, 200, 150, 150), moving: moving, index: index) == "outer",
                "the moved container is not a target for itself")
        #expect(NoteHierarchy.dropTarget("free", frame: Self.rect(440, 40), moving: [], index: index) == nil, "a locked container takes nothing")
        #expect(NoteHierarchy.dropTarget("free", frame: Self.rect(900, 0), moving: [], index: index) == nil)
    }

    @Test("Rotated frames: hit inside the rotated shape only, bounds in the index, rectangle selection by the shape (RT-1, RT-3, RT-4)")
    func rotatedGeometry() {
        // A 100 x 20 bar rotated 90° about its center (50, 10): it spans x 40...60, y -40...60.
        let index = Self.index([Item(id: "bar", frame: Self.rect(0, 0, 100, 20), angle: .degrees(90))])
        #expect(index.topmostPosition(at: CGPoint(x: 50, y: 50)) == 0, "inside the rotated bar")
        #expect(index.topmostPosition(at: CGPoint(x: 90, y: 10)) == nil, "inside the unrotated frame only")
        let bounds = index.bounds[0]
        #expect(abs(bounds.minX - 40) < 1e-9 && abs(bounds.maxY - 60) < 1e-9)
        #expect(index.positions(meeting: Self.rect(45, 45, 5, 5)) == [0])
        #expect(index.positions(meeting: Self.rect(80, 0, 10, 10)).isEmpty, "the rectangle meets only the unrotated frame")
    }

    @Test("Resizing a rotated content by any of the eight handles keeps the point across where it was (RT-6, RH-4); an unrotated one snaps its corner (SN-1)")
    func resize() {
        let start = Self.rect(100, 100, 80, 40)
        let angle = CGFloat.pi / 6
        for handle in ResizeHandle.allCases {
            let fixed = RotatedFrame(start, angle: angle).toWorld(handle.fixedPoint(of: start))
            let frame = handle.resized(start, by: CGSize(width: 23, height: -17), rule: NoteResizeRule(), angle: angle, grid: nil)
            let after = RotatedFrame(frame, angle: angle).toWorld(handle.fixedPoint(of: frame))
            #expect(abs(after.x - fixed.x) < 1e-9 && abs(after.y - fixed.y) < 1e-9, "\(handle)")
            #expect(frame.size != start.size)
        }
        let snapped = ResizeHandle.bottomTrailing.resized(start, by: CGSize(width: 13, height: 7), rule: NoteResizeRule(), angle: 0, grid: 10)
        #expect(snapped.maxX == 190 && snapped.maxY == 150 && snapped.origin == start.origin)
    }

    @Test("A snapped drag puts the pressed content's origin on the grid (SN-1)")
    func snappedDrag() {
        var machine = InteractionMachine<String>()
        _ = machine.pressContent(
            "a", additive: false, at: CGPoint(x: 15, y: 15), selection: [], editing: nil,
            framesInDataOrder: { _ in [("a", Self.rect(3, 4))] },
            snap: .init(grid: 10, origin: CGPoint(x: 3, y: 4))
        )
        machine.move(to: CGPoint(x: 28, y: 22), contents: { _ in [] })
        #expect(machine.overrides["a"]?.origin == CGPoint(x: 20, y: 10))
        let effects = machine.release(selection: ["a"], isPresent: { _ in true })
        #expect(effects.contains(.edit(.move([NoteFrameChange(id: "a", before: Self.rect(3, 4), after: Self.rect(20, 10))]))))
    }

    @Test("An app change during a drag that pins, re-parents or adds a member cancels it (G-2)")
    func appChangeCancels() {
        var index = Self.index([
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
            Item(id: "b", frame: Self.rect(300, 10)),
        ])
        func pressGroup() -> InteractionMachine<String> {
            var machine = InteractionMachine<String>()
            _ = machine.pressContent(
                "g", additive: false, at: .zero, selection: [], editing: nil,
                framesInDataOrder: { NoteHierarchy.moveSet($0, index: index) },
                hierarchy: { NoteHierarchy.hierarchy($0, index: index) }
            )
            machine.move(to: CGPoint(x: 5, y: 5), contents: { _ in [] })
            return machine
        }
        var machine = pressGroup()
        let frame: (String) -> CGRect? = { id in index.positionByID[id].map { index.frames[$0] } }
        // Unrelated change: the drag goes on.
        #expect(machine.appDataChanged(frame: frame, hierarchy: NoteHierarchy.probe(index)).isEmpty)
        #expect(machine.isActive)
        // b becomes a member of the dragged group: cancelled.
        index = Self.index([
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
            Item(id: "b", frame: Self.rect(300, 10), parent: "g"),
        ])
        #expect(machine.appDataChanged(frame: frame, hierarchy: NoteHierarchy.probe(index)) == [.event(.ended(.drag(["g", "a"]), committed: false))])
        // A member becomes locked: cancelled.
        index = Self.index([
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g"),
        ])
        machine = pressGroup()
        index = Self.index([
            Item(id: "g", frame: Self.rect(0, 0, 200, 200), isGroup: true),
            Item(id: "a", frame: Self.rect(10, 10), parent: "g", isLocked: true),
        ])
        #expect(!machine.appDataChanged(frame: frame, hierarchy: NoteHierarchy.probe(index)).isEmpty)
        #expect(!machine.isActive)
    }
}

/// Stage 3b rotation of connector ends and ports (RT-7) and the group frame helper (G-7).
@Suite("Note rotation geometry and group frames")
@MainActor
struct NoteRotationGeometryTests {

    @Test("A connector end leaves a rotated content through its rotated border, facing out (RT-7)")
    func rotatedBorder() {
        // 100 x 20 rotated 90° about (50, 10): its border toward a point far right is its
        // former top or bottom side, now at x = 60.
        let placement = RotatedFrame(CGRect(x: 0, y: 0, width: 100, height: 20), angle: .pi / 2)
        let end = ConnectorGeometry.border(of: placement, toward: CGPoint(x: 500, y: 10))
        #expect(abs(end.point.x - 60) < 1e-9 && abs(end.point.y - 10) < 1e-9)
        #expect(abs((end.direction?.dx ?? 0) - 1) < 1e-9, "facing the target")
    }

    @Test("Ports turn with their content (RT-7)")
    func rotatedPorts() {
        let registry = PortRegistry<String>()
        let frame = CGRect(x: 0, y: 0, width: 100, height: 20)
        guard let right = registry.resolve("a", port: "trailing", frame: frame, angle: .pi / 2) else {
            Issue.record("the standard trailing port resolves")
            return
        }
        // The trailing port (100, 10) turns about (50, 10) to (50, 60), facing down.
        #expect(abs(right.point.x - 50) < 1e-9 && abs(right.point.y - 60) < 1e-9)
        #expect(abs((right.direction?.dy ?? 0) - 1) < 1e-9)
        #expect(registry.ports(of: "a", frame: frame, angle: .pi / 2).contains { abs($0.point.y - 60) < 1e-9 })
    }

    @Test("A group frame encloses its members with padding and a header (G-7)")
    func groupFrame() {
        let frame = NoteGroup.frame(
            enclosing: [CGRect(x: 10, y: 20, width: 30, height: 30), CGRect(x: 60, y: 40, width: 20, height: 20)],
            padding: EdgeInsets(top: 4, leading: 5, bottom: 6, trailing: 7), header: 10
        )
        #expect(frame == CGRect(x: 5, y: 6, width: 82, height: 60))
        #expect(NoteGroup.frame(enclosing: [CGRect]()) == nil)
        let rotated = NoteGroup.frame(enclosing: [(CGRect(x: 0, y: 0, width: 100, height: 20), Angle.degrees(90))])
        #expect(rotated.map { abs($0.minX - 40) < 1e-9 && abs($0.minY + 40) < 1e-9 } == true)
    }
}
