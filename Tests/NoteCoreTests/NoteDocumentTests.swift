import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import NoteCore

/// Stage 3f: decoding older shapes (D-1), loading contents and posters (D-4), and
/// offscreen snapshots (D-3).
@Suite("Note documents")
@MainActor
struct NoteDocumentTests {

    // MARK: - Decoding (D-1)

    @Test("A connection written before joints existed decodes without joints; the current shape round-trips (D-1)")
    func connectionShapes() throws {
        let old = Data(#"{"source":{"content":"a","port":"trailing"},"target":{"content":"b"}}"#.utf8)
        let decoded = try JSONDecoder().decode(NoteConnection<String>.self, from: old)
        #expect(decoded == NoteConnection(source: NoteEndpoint("a", port: "trailing"), target: NoteEndpoint("b")))
        let current = NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"), joints: [
            NoteJoint(CGPoint(x: 1, y: 2), incoming: CGVector(dx: 3, dy: 4)),
        ])
        #expect(try JSONDecoder().decode(NoteConnection<String>.self, from: JSONEncoder().encode(current)) == current)
        let joint = try JSONDecoder().decode(NoteJoint.self, from: Data(#"{"point":[5,6]}"#.utf8))
        #expect(joint == NoteJoint(CGPoint(x: 5, y: 6)))
    }

    @Test("A table decodes into a rectangular shape with a clamped header count; corrupt sizes are errors (D-1)")
    func tableShapes() throws {
        let ragged = Data(#"{"columnWidths":[50,60],"minimumRowHeights":[20,20,20],"cells":[["a","b","c"],["d"]],"headerRowCount":7}"#.utf8)
        let table = try JSONDecoder().decode(NoteTableContent.self, from: ragged)
        #expect(table.cells == [["a", "b"], ["d", ""], ["", ""]])
        #expect(table.headerRowCount == 3)
        #expect(try JSONDecoder().decode(NoteTableContent.self, from: JSONEncoder().encode(table)) == table)
        let negative = Data(#"{"columnWidths":[-5],"minimumRowHeights":[20],"cells":[["a"]],"headerRowCount":0}"#.utf8)
        #expect {
            _ = try JSONDecoder().decode(NoteTableContent.self, from: negative)
        } throws: { error in
            if case DecodingError.dataCorrupted = error { true } else { false }
        }
    }

    // MARK: - Loading (D-4)

    static func snapshot() -> NoteLiveSnapshot { NoteLiveSnapshot(cgImage: LiveNodeTests.image(20, 20), scale: 1) }

    @Test("No poster is stored while loading; a handoff refused for it retries when loading ends (D-4)", .timeLimit(.minutes(1)))
    func loadingHandoff() async {
        let live = LiveCoordinator()
        live.register("a", phase: .rasterize, policy: .onInteraction)
        var captures = 0
        live.setInteractionEndProvider({
            captures += 1
            return live.store(Self.snapshot(), for: "a", size: CGSize(width: 20, height: 20))
        }, for: "a")
        live.setLoading(["a"])
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")
        await LiveNodeTests.settle { captures == 1 }
        #expect(live.latched == ["a"], "the refused capture keeps the live view")
        #expect(live.poster(for: "a", size: CGSize(width: 20, height: 20)) == nil)
        live.setLoading([])
        await LiveNodeTests.settle { live.latched.isEmpty }
        #expect(captures == 2 && live.latched.isEmpty)
        #expect(live.poster(for: "a", size: CGSize(width: 20, height: 20)) != nil)
    }

    @Test("Loading that ends while a refused capture is still running retries from its completion (D-4)", .timeLimit(.minutes(1)))
    func loadingEndsInFlight() async {
        let live = LiveCoordinator()
        live.register("a", phase: .rasterize, policy: .onInteraction)
        var captures = 0
        var release: CheckedContinuation<Void, Never>?
        live.setInteractionEndProvider({
            captures += 1
            let stored = live.store(Self.snapshot(), for: "a", size: CGSize(width: 20, height: 20))
            if captures == 1 { await withCheckedContinuation { release = $0 } }
            return stored
        }, for: "a")
        live.setLoading(["a"])
        live.setIntent(true, for: "a")
        live.setIntent(false, for: "a")
        await LiveNodeTests.settle { release != nil }
        live.setLoading([])            // the refused capture has not returned yet
        release?.resume()
        await LiveNodeTests.settle { live.latched.isEmpty }
        #expect(captures == 2 && live.latched.isEmpty)
    }

    // MARK: - Snapshots (D-3)

    struct Item: Identifiable {
        let id: String
        var frame: CGRect
        var live = false
        var loading = false
    }

    struct Link: Identifiable {
        let id: String
        var connection: NoteConnection<String>
    }

    struct ItemView: View {
        let item: Item
        var body: some View {
            if item.live {
                LiveNode { Color.green } placeholder: { Color.gray }
            } else {
                Color(red: 1, green: 0, blue: 0)
            }
        }
    }

    static func snapshot(_ items: [Item], links: [Link] = [], of region: CGRect? = nil, scale: CGFloat = 1) throws(NoteSnapshotError) -> NoteSnapshot<String> {
        try Note {
            NoteContents(items, frame: \.frame) { ItemView(item: $0) }
                .loading { $0.loading }
            NoteConnectors(links, connection: \.connection) { _ in NoteConnectorStyle(color: Color(red: 0, green: 0, blue: 1), lineWidth: 4, targetMark: .none) }
        }
        .snapshot(of: region, scale: scale)
    }

    /// The pixel at (x, y) from the top-left, unpremultiplied, in sRGB.
    static func rgba(_ image: CGImage, _ x: Int, _ y: Int) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0, 0, 0) }
        // Draw the image so that pixel (x, y) from the top lands on the context's one pixel.
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        let a = CGFloat(pixel[3]) / 255
        guard a > 0 else { return (0, 0, 0, 0) }
        return (CGFloat(pixel[0]) / 255 / a, CGFloat(pixel[1]) / 255 / a, CGFloat(pixel[2]) / 255 / a, a)
    }

    @Test("A snapshot draws the contents and connectors of all contents' bounds, transparent elsewhere (D-3)")
    func snapshotDraws() throws {
        let items = [Item(id: "a", frame: CGRect(x: 100, y: 100, width: 40, height: 40)), Item(id: "b", frame: CGRect(x: 200, y: 100, width: 40, height: 40))]
        let links = [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))]
        let snapshot = try Self.snapshot(items, links: links, scale: 2)
        #expect(snapshot.region == CGRect(x: 100, y: 100, width: 140, height: 40))
        #expect(snapshot.image.width == 280 && snapshot.image.height == 80)
        #expect(Self.rgba(snapshot.image, 40, 40).r > 0.9, "a")
        #expect(Self.rgba(snapshot.image, 240, 40).r > 0.9, "b")
        let line = Self.rgba(snapshot.image, 140, 40)
        #expect(line.b > 0.9 && line.r < 0.2, "the connector between them")
        #expect(Self.rgba(snapshot.image, 140, 4).a < 0.01, "nothing drawn")
        #expect(snapshot.incomplete.isEmpty)
        let region = try Self.snapshot(items, of: CGRect(x: 90, y: 90, width: 20, height: 20))
        #expect(Self.rgba(region.image, 15, 15).r > 0.9 && Self.rgba(region.image, 5, 5).a < 0.01)
    }

    @Test("A connector is drawn over a content behind the connectors and under the others (Z-1)")
    func behindConnectors() throws {
        // a ──── over "back" and "card" ──── b; "back" is last in the data.
        let items = [
            Item(id: "a", frame: CGRect(x: 0, y: 0, width: 20, height: 40)), Item(id: "b", frame: CGRect(x: 180, y: 0, width: 20, height: 40)),
            Item(id: "card", frame: CGRect(x: 100, y: 0, width: 20, height: 40)), Item(id: "back", frame: CGRect(x: 40, y: 0, width: 100, height: 40)),
        ]
        let links = [Link(id: "ab", connection: NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b")))]
        func image(behind: Set<String>) throws -> CGImage {
            try Note {
                NoteContents(items, frame: \.frame) { item in
                    item.id == "back" ? Color(red: 0, green: 1, blue: 0) : Color(red: 1, green: 0, blue: 0)
                }
                .behindConnectors { behind.contains($0.id) }
                NoteConnectors(links, connection: \.connection) { _ in NoteConnectorStyle(color: Color(red: 0, green: 0, blue: 1), lineWidth: 4, targetMark: .none) }
            }
            .snapshot().image
        }
        let declared = try image(behind: ["back"])
        #expect(Self.rgba(declared, 60, 20).b > 0.9, "the connector over the content behind it")
        #expect(Self.rgba(declared, 60, 5).g > 0.9, "which is drawn")
        #expect(Self.rgba(declared, 110, 20).r > 0.9, "under a card, which is in front of the content behind")
        #expect(Self.rgba(declared, 160, 20).b > 0.9)
        let undeclared = try image(behind: [])
        #expect(Self.rgba(undeclared, 60, 20).g > 0.9 && Self.rgba(undeclared, 110, 20).g > 0.9, "in data order without it")
    }

    @Test("Every content of the region is drawn in the one pass, more than a pass normally admits (D-3)")
    func snapshotAdmitsAll() throws {
        // 100 contents in a 10 x 10 grid, far more than the default admissions per pass.
        let items = (0..<100).map { i in Item(id: "c\(i)", frame: CGRect(x: CGFloat(i % 10) * 20, y: CGFloat(i / 10) * 20, width: 10, height: 10)) }
        let snapshot = try Self.snapshot(items)
        let drawn = (0..<100).filter { i in Self.rgba(snapshot.image, (i % 10) * 20 + 5, (i / 10) * 20 + 5).r > 0.9 }
        #expect(drawn.count == 100)
    }

    @Test("Live contents without a poster, loading contents and connectors to declared ports are incomplete (D-3, D-4)")
    func snapshotIncomplete() throws {
        let items = [
            Item(id: "live", frame: CGRect(x: 0, y: 0, width: 40, height: 40), live: true),
            Item(id: "loading", frame: CGRect(x: 60, y: 0, width: 40, height: 40), loading: true),
            Item(id: "plain", frame: CGRect(x: 120, y: 0, width: 40, height: 40)),
        ]
        let links = [
            Link(id: "standard", connection: NoteConnection(source: NoteEndpoint("plain", port: NotePort.top), target: NoteEndpoint("loading"))),
            Link(id: "declared", connection: NoteConnection(source: NoteEndpoint("plain", port: "row-0"), target: NoteEndpoint("live"))),
        ]
        let snapshot = try Self.snapshot(items, links: links)
        #expect(snapshot.incomplete == ["live", "loading", "declared"])
        let live = Self.rgba(snapshot.image, 20, 20)
        #expect(live.g < 0.6, "the placeholder, not the live view")
    }

    @Test("Empty, non-finite or oversized regions are typed errors (D-3)")
    func snapshotErrors() {
        #expect(throws: NoteSnapshotError.emptyRegion) { _ = try Self.snapshot([]) }
        #expect(throws: NoteSnapshotError.emptyRegion) { _ = try Self.snapshot([], of: CGRect(x: 0, y: 0, width: 0, height: 10)) }
        #expect(throws: NoteSnapshotError.emptyRegion) { _ = try Self.snapshot([], of: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10)) }
        #expect(throws: NoteSnapshotError.tooLarge) { _ = try Self.snapshot([], of: CGRect(x: 0, y: 0, width: 9_000, height: 10), scale: 2) }
    }
}
