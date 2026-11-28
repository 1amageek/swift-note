import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// The declaration API (Stage 3a A-1..A-3).
@Suite("Note declaration")
@MainActor
struct NoteDeclarationTests {

    struct Card: Identifiable { let id: String; var frame: CGRect }
    struct Photo: Identifiable { let id: String; var rect: CGRect }
    struct Link: Identifiable { let id: String; var connection: NoteConnection<String> }

    static let cards = [Card(id: "a", frame: CGRect(x: 0, y: 0, width: 10, height: 10)),
                        Card(id: "b", frame: CGRect(x: 20, y: 0, width: 10, height: 10))]
    static let photos = [Photo(id: "p", rect: CGRect(x: 0, y: 0, width: 30, height: 30)),
                         Photo(id: "a", rect: CGRect(x: 50, y: 0, width: 10, height: 10))]
    static let links = [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))]

    @NoteContentBuilder
    static func declaration(photos showsPhotos: Bool, links showsLinks: Bool) -> some NoteContent<String> {
        NoteContents(cards, frame: \.frame) { Text($0.id) }
        if showsPhotos {
            NoteContents(photos, frame: \.rect) { Color.blue.opacity($0.id == "p" ? 1 : 0.5) }
        } else {
            NoteConnectors([Link](), connection: \.connection)
        }
        if showsLinks {
            NoteConnectors(links, connection: \.connection)
        }
    }

    static func collect(_ content: some NoteContent<String>) -> NoteDeclaration<String> {
        var declaration = NoteDeclaration<String>()
        content._declare(into: &declaration)
        return declaration
    }

    @Test("The builder keeps collections in order through if, if/else and optionals (A-1, A-3)")
    func builderForms() {
        let all = Self.collect(Self.declaration(photos: true, links: true))
        #expect(all.sources.count == 2)
        #expect(all.connectors.map(\.id) == ["ab"])
        let none = Self.collect(Self.declaration(photos: false, links: false))
        #expect(none.sources.count == 1)
        #expect(none.connectors.isEmpty)
    }

    @Test("The index reads collections of different types in declaration order; a duplicate ID across them is reported (A-1, A-3)")
    func indexAcrossCollections() {
        let declaration = Self.collect(Self.declaration(photos: true, links: false))
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        #expect(index.ids == ["a", "b", "p"], "the second collection's \"a\" duplicates the first's")
        #expect(index.sourceIndices == [0, 0, 1])
        #expect(index.dataOffsets == [0, 1, 0])
        #expect(index.issues == [.duplicateID("a")])
        #expect(index.frames[2] == CGRect(x: 0, y: 0, width: 30, height: 30), "read through the second collection's key path")
        // The later collection is drawn over the earlier one: it wins the hit.
        #expect(index.topmostPosition(at: CGPoint(x: 5, y: 5)) == 2)
    }

    @Test("Per-collection behavior is read for one content on demand (A-4)")
    func behaviorOnDemand() {
        var asked: [String] = []
        let contents = NoteContents(Self.cards, frame: \.frame) { Text($0.id) }
            .editable { card in asked.append(card.id); return card.id == "b" }
            .resizeRule { $0.id == "a" ? .fixed : NoteResizeRule() }
        var declaration = NoteDeclaration<String>()
        contents._declare(into: &declaration)
        let index = ContentIndex<String>(cellSize: 64)
        index.sync(declaration.sources, cellSize: 64)
        #expect(asked.isEmpty, "rebuilding the index reads only geometry")
        let source = declaration.sources[0]
        #expect(source.isEditable(at: 1) && !source.isEditable(at: 0))
        #expect(asked == ["b", "a"])
        #expect(!source.resizeRule(at: 0).isResizable && source.resizeRule(at: 1).isResizable)
    }
}
