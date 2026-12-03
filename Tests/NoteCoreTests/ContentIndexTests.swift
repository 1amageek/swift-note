import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

@Suite("ContentIndex")
@MainActor
struct ContentIndexTests {

    struct Card: Identifiable {
        let id: String
        var frame: CGRect
    }

    @Test("Sync keeps valid contents in data order with their data offsets", .timeLimit(.minutes(1)))
    func dataOrder() {
        let index = ContentIndex<String>(cellSize: 128)
        let cards = [
            Card(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)),
            Card(id: "b", frame: CGRect(x: 50, y: 0, width: 10, height: 10)),
            Card(id: "c", frame: CGRect(x: 100, y: 0, width: 10, height: 10)),
        ]
        index.sync(cards, frame: \.frame, cellSize: 128)
        #expect(index.ids == ["a", "b", "c"])
        #expect(index.dataOffsets == [0, 1, 2])
        #expect(index.positionByID["b"] == 1)
        #expect(index.positions(intersecting: CGRect(x: 45, y: -5, width: 70, height: 20)) == [1, 2])
        #expect(index.issues.isEmpty)
    }

    @Test("Duplicate IDs and invalid frames are excluded and reported (I-6)", .timeLimit(.minutes(1)))
    func issues() {
        let index = ContentIndex<String>(cellSize: 128)
        let cards = [
            Card(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)),
            Card(id: "a", frame: CGRect(x: 20, y: 0, width: 10, height: 10)),
            Card(id: "n", frame: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)),
            Card(id: "z", frame: CGRect(x: 0, y: 0, width: 0, height: 10)),
            Card(id: "neg", frame: CGRect(x: 0, y: 0, width: -10, height: 10)),
            Card(id: "b", frame: CGRect(x: 40, y: 0, width: 10, height: 10)),
        ]
        index.sync(cards, frame: \.frame, cellSize: 128)
        #expect(index.ids == ["a", "b"])
        #expect(index.dataOffsets == [0, 5])
        #expect(index.issues == [.duplicateID("a"), .invalidFrame("n"), .invalidFrame("z"), .invalidFrame("neg")])
        #expect(index.issueRevision == 1)
        // The first element with the duplicated ID keeps its frame.
        #expect(index.frames[0].minX == 0)
    }

    @Test("Revision advances on every sync; issue revision only when issues exist", .timeLimit(.minutes(1)))
    func revisions() {
        let index = ContentIndex<String>(cellSize: 128)
        let clean = [Card(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
        index.sync(clean, frame: \.frame, cellSize: 128)
        index.sync(clean, frame: \.frame, cellSize: 128)
        #expect(index.revision == 2)
        #expect(index.issueRevision == 0)
        index.sync(clean + clean, frame: \.frame, cellSize: 128)
        #expect(index.issueRevision == 1)
        #expect(index.issues == [.duplicateID("a")])
        index.sync(clean, frame: \.frame, cellSize: 128)
        #expect(index.issues.isEmpty)
        #expect(index.issueRevision == 1)
    }

    @Test("Changing the cell size rebuilds the grid with the new size", .timeLimit(.minutes(1)))
    func cellSizeChange() {
        let index = ContentIndex<String>(cellSize: 128)
        let cards = (0..<50).map { Card(id: "\($0)", frame: CGRect(x: CGFloat($0) * 100, y: 0, width: 50, height: 50)) }
        index.sync(cards, frame: \.frame, cellSize: 128)
        let before = index.positions(intersecting: CGRect(x: 950, y: 0, width: 400, height: 10))
        index.sync(cards, frame: \.frame, cellSize: 1_024)
        #expect(index.positions(intersecting: CGRect(x: 950, y: 0, width: 400, height: 10)) == before)
    }

    @Test("Topmost hit is the last content in data order containing the point", .timeLimit(.minutes(1)))
    func topmost() {
        let index = ContentIndex<String>(cellSize: 64)
        let cards = [
            Card(id: "back", frame: CGRect(x: 0, y: 0, width: 100, height: 100)),
            Card(id: "front", frame: CGRect(x: 50, y: 50, width: 100, height: 100)),
        ]
        index.sync(cards, frame: \.frame, cellSize: 64)
        #expect(index.topmostPosition(at: CGPoint(x: 75, y: 75)).map { index.ids[$0] } == "front")
        #expect(index.topmostPosition(at: CGPoint(x: 10, y: 10)).map { index.ids[$0] } == "back")
        #expect(index.topmostPosition(at: CGPoint(x: 200, y: 200)) == nil)
    }

    @Test("A content behind the connectors is hit after the others, whatever the data order (Z-2)", .timeLimit(.minutes(1)))
    func behindConnectors() {
        let cards = [
            Card(id: "card", frame: CGRect(x: 0, y: 0, width: 100, height: 100)),
            Card(id: "back", frame: CGRect(x: 50, y: 50, width: 100, height: 100)),
            Card(id: "area", frame: CGRect(x: 60, y: 60, width: 20, height: 20)),
        ]
        func index(_ behind: Set<String>?) -> ContentIndex<String> {
            let contents = NoteContents(cards, frame: \.frame) { _ in EmptyView() }
            var declaration = NoteDeclaration<String>()
            (behind.map { ids in contents.behindConnectors { ids.contains($0.id) } } ?? contents)._declare(into: &declaration)
            let index = ContentIndex<String>(cellSize: 64)
            index.sync(declaration.sources, cellSize: 64)
            return index
        }
        func hit(_ index: ContentIndex<String>, _ x: CGFloat, _ y: CGFloat) -> String? {
            index.topmostPosition(at: CGPoint(x: x, y: y)).map { index.ids[$0] }
        }
        let declared = index(["back", "area"])
        #expect(hit(declared, 70, 70) == "card", "in front of both, though first in the data")
        #expect(hit(declared, 120, 120) == "back")
        #expect(declared.drawingOrder([0, 1, 2]) == [1, 2, 0])
        let one = index(["back"])
        #expect(hit(one, 70, 70) == "area")
        for same in [index(nil), index([])] {
            #expect(hit(same, 70, 70) == "area" && hit(same, 90, 90) == "back")
            #expect(same.drawingOrder([0, 1, 2]) == [0, 1, 2])
        }
    }
}
