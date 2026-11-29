import CoreGraphics
import SwiftUI
import Testing
@testable import NoteCore

/// Connector geometry, index, connection drag transitions and deletion (Stage 2h).
@Suite("Connectors")
@MainActor
struct NoteConnectorTests {

    struct Card: Identifiable { let id: String; var frame: CGRect }

    static func contents(_ frames: [String: CGRect]) -> ContentIndex<String> {
        let index = ContentIndex<String>(cellSize: 512)
        index.sync(frames.sorted { $0.key < $1.key }.map { Card(id: $0.key, frame: $0.value) }, frame: \.frame, cellSize: 512)
        return index
    }

    static func record(_ id: String, _ source: String, _ target: String, sourcePort: String? = nil, targetPort: String? = nil) -> ConnectorRecord<String> {
        ConnectorRecord(id: id, connection: NoteConnection(source: NoteEndpoint(source, port: sourcePort), target: NoteEndpoint(target, port: targetPort)), style: NoteConnectorStyle())
    }

    @Test("An end without a port attaches where the line toward the other end leaves the frame", .timeLimit(.minutes(1)))
    func border() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(ConnectorGeometry.border(of: frame, toward: CGPoint(x: 300, y: 25)) == .init(point: CGPoint(x: 100, y: 25), direction: CGVector(dx: 1, dy: 0)))
        #expect(ConnectorGeometry.border(of: frame, toward: CGPoint(x: 50, y: -200)) == .init(point: CGPoint(x: 50, y: 0), direction: CGVector(dx: 0, dy: -1)))
        let (a, b) = ConnectorGeometry.ends(
            source: (frame, nil), target: (CGRect(x: 300, y: 0, width: 100, height: 50), "top")
        ) { name, frame, _ in name == "top" ? (CGPoint(x: frame.midX, y: frame.minY), CGVector(dx: 0, dy: -1)) : nil }
        #expect(b.point == CGPoint(x: 350, y: 0))
        #expect(a.point.x == 100, "the free end aims at the other end's port")
    }

    @Test("Shapes: straight midpoint, curved ends, orthogonal right angles, arrow and dot marks", .timeLimit(.minutes(1)))
    func shapes() {
        let start = ConnectorGeometry.End(point: CGPoint(x: 0, y: 0), direction: CGVector(dx: 1, dy: 0))
        let end = ConnectorGeometry.End(point: CGPoint(x: 200, y: 100), direction: CGVector(dx: -1, dy: 0))
        let straight = ConnectorGeometry.shape(from: start, to: end, style: NoteConnectorStyle(route: .straight, targetMark: .arrow))
        #expect(straight.labelPoint == CGPoint(x: 100, y: 50))
        #expect(straight.marks.boundingRect.maxX <= 200.5 && straight.marks.boundingRect.maxX >= 199.5, "the arrow tip is at the target")
        let curved = ConnectorGeometry.shape(from: start, to: end, style: NoteConnectorStyle(route: .curved, sourceMark: .dot, targetMark: .none))
        #expect(curved.line.boundingRect.minX <= 0.01 && curved.line.boundingRect.maxX >= 199.99)
        #expect(curved.marks.boundingRect.midX.magnitude < 0.01, "the dot is at the source")
        let orthogonal = ConnectorGeometry.shape(from: start, to: end, style: NoteConnectorStyle(route: .orthogonal, targetMark: .none))
        var points: [CGPoint] = []
        orthogonal.line.forEach { element in
            switch element {
            case .move(let p), .line(let p): points.append(p)
            default: Issue.record("orthogonal routes are polylines")
            }
        }
        for (a, b) in zip(points, points.dropFirst()) {
            #expect(a.x == b.x || a.y == b.y, "segment \(a) -> \(b) is axis-aligned")
        }
    }

    @Test("The index keeps connectors between present contents and reports the others (C-1)", .timeLimit(.minutes(1)))
    func index() {
        let contents = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 2_000, y: 0, width: 50, height: 50)])
        let index = ConnectorIndex<String>(cellSize: 512)
        index.sync([
            Self.record("ab", "a", "b"),
            Self.record("ax", "a", "missing"),
            Self.record("a", "a", "b"),
            Self.record("ab", "b", "a"),
        ], contents: contents, cellSize: 512)
        #expect(index.records.map(\.id) == ["ab"])
        #expect(index.issues == [.danglingConnector("ax"), .duplicateID("a"), .duplicateID("ab")])
        #expect(index.attached["a"] == [0] && index.attached["b"] == [0])
        #expect(index.positions(intersecting: CGRect(x: 1_000, y: 0, width: 10, height: 10)) == [0], "bounds span both ends")
        #expect(index.positions(intersecting: CGRect(x: 0, y: 5_000, width: 10, height: 10)).isEmpty)
    }

    @Test("A pass draws connectors attached to moved contents even when their indexed bounds are off screen (C-2)", .timeLimit(.minutes(1)))
    func movedContents() {
        let contents = Self.contents([
            "a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50),
            "c": CGRect(x: 0, y: 100, width: 50, height: 50),
        ])
        let index = ConnectorIndex<String>(cellSize: 512)
        index.sync([Self.record("ab", "a", "b"), Self.record("bc", "b", "c")], contents: contents, cellSize: 512)
        // The view was scrolled during a drag of "a": the indexed bounds are far away.
        let visible = CGRect(x: 0, y: 5_000, width: 400, height: 300)
        #expect(index.positions(intersecting: visible, attachedTo: [String]()).isEmpty)
        #expect(index.positions(intersecting: visible, attachedTo: ["a"]) == [0])
        #expect(index.positions(intersecting: visible, attachedTo: ["c", "a"]) == [0, 1], "in data order, without repeats")
    }

    @Test("After contents move, the index's fast path finds connectors where they are now", .timeLimit(.minutes(1)))
    func fastPath() {
        let records = [Self.record("ab", "a", "b"), Self.record("bc", "b", "c")]
        let index = ConnectorIndex<String>(cellSize: 512)
        let before = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50), "c": CGRect(x: 200, y: 0, width: 50, height: 50)])
        index.sync(records, contents: before, cellSize: 512)
        #expect(index.positions(intersecting: CGRect(x: 9_000, y: 9_000, width: 10, height: 10)).isEmpty)
        let after = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50), "c": CGRect(x: 9_000, y: 9_000, width: 50, height: 50)])
        index.sync(records, contents: after, cellSize: 512)
        #expect(index.positions(intersecting: CGRect(x: 9_000, y: 9_000, width: 10, height: 10)) == [1])
        let removed = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50)])
        index.sync(records, contents: removed, cellSize: 512)
        #expect(index.records.map(\.id) == ["ab"])
        #expect(index.issues == [.danglingConnector("bc")])
    }

    @Test("Delete names contents first, then selected and attached connectors, in data order", .timeLimit(.minutes(1)))
    func deletion() {
        let contents = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50), "c": CGRect(x: 200, y: 0, width: 50, height: 50)])
        let index = ConnectorIndex<String>(cellSize: 512)
        index.sync([Self.record("bc", "b", "c"), Self.record("ab", "a", "b"), Self.record("ac", "a", "c")], contents: contents, cellSize: 512)
        #expect(NoteDeletion.of(["bc"], contents: contents, connectors: index) == ["bc"])
        #expect(NoteDeletion.of(["a", "missing"], contents: contents, connectors: index) == ["a", "ab", "ac"])
        #expect(NoteDeletion.of(["c", "ab"], contents: contents, connectors: index) == ["c", "bc", "ab", "ac"])
    }

    @Test("The fast path keeps only valid connectors: a left-out duplicate never shifts the records (C-1)", .timeLimit(.minutes(1)))
    func fastPathKeepsExclusions() {
        let contents = Self.contents(["A": CGRect(x: 0, y: 0, width: 50, height: 50), "B": CGRect(x: 100, y: 0, width: 50, height: 50)])
        let index = ConnectorIndex<String>(cellSize: 512)
        let input = [Self.record("A", "A", "B"), Self.record("k2", "A", "B")]
        index.sync(input, contents: contents, cellSize: 512)
        index.sync(input, contents: contents, cellSize: 512)
        #expect(index.records.map(\.id) == ["k2"])
        #expect(index.positionByID["k2"].map { index.records[$0].id } == "k2")
        #expect(NoteDeletion.of(["B"], contents: contents, connectors: index) == ["B", "k2"],
                "deleting B never names content A")
    }

    @Test("The fast path still reports a connector whose ID a new content takes (C-1)", .timeLimit(.minutes(1)))
    func fastPathNewContentCollision() {
        let index = ConnectorIndex<String>(cellSize: 512)
        let input = [Self.record("x", "a", "b")]
        index.sync(input, contents: Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50)]), cellSize: 512)
        #expect(index.records.map(\.id) == ["x"])
        let added = Self.contents([
            "a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50), "x": CGRect(x: 0, y: 200, width: 50, height: 50),
        ])
        index.sync(input, contents: added, cellSize: 512)
        #expect(index.records.isEmpty)
        #expect(index.issues == [.duplicateID("x")])
    }

    @Test("Delete also names dangling connectors attached to deleted contents", .timeLimit(.minutes(1)))
    func deletionIncludesDangling() {
        let contents = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 100, y: 0, width: 50, height: 50)])
        let index = ConnectorIndex<String>(cellSize: 512)
        index.sync([Self.record("ab", "a", "b"), Self.record("ax", "a", "missing"), Self.record("xb", "missing", "b")], contents: contents, cellSize: 512)
        #expect(NoteDeletion.of(["a"], contents: contents, connectors: index) == ["a", "ab", "ax"])
    }

    @Test("Ports declared by a removed content are dropped", .timeLimit(.minutes(1)))
    func portsPruned() {
        let registry = PortRegistry<String>()
        registry.declare("t", ports: [NotePort("p", position: CGPoint(x: 10, y: 10), direction: .trailing, isHandle: true)], size: CGSize(width: 100, height: 40))
        registry.declare("u", ports: [NotePort("q", position: CGPoint(x: 10, y: 10), direction: .trailing, isHandle: true)], size: CGSize(width: 100, height: 40))
        registry.prune(keeping: { $0 == "u" })
        let frame = CGRect(x: 0, y: 0, width: 100, height: 40)
        #expect(registry.handles(of: "t", frame: frame).isEmpty)
        #expect(registry.resolve("t", port: "p", frame: frame) == nil)
        #expect(registry.handles(of: "u", frame: frame).map(\.name) == ["q"])
    }

    @Test("Labels are drawn with the style's font, colors and background; no background draws none", .timeLimit(.minutes(1)))
    func labelStyle() {
        func pixel(_ style: NoteConnectorStyle, at point: CGPoint) -> (r: UInt8, g: UInt8, b: UInt8)? {
            let snapshot = RenderSnapshot(
                viewport: Viewport(), connectorStrokes: [], connectorFills: [],
                connectorLabels: [.init(text: "i", point: CGPoint(x: 60, y: 30), style: style)],
                chunks: [], interaction: nil, layerFrames: [], placeholders: [], placeholderColor: .clear,
                placeholderCornerRadius: 0, decoration: nil
            )
            let renderer = ImageRenderer(content: Canvas { context, _ in NoteRenderer.draw(snapshot, in: &context) }
                .frame(width: 120, height: 60).background(Color.black))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            var data = [UInt8](repeating: 0, count: 4)
            guard let bitmap = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.draw(image, in: CGRect(x: -point.x, y: -(CGFloat(image.height) - 1 - point.y), width: CGFloat(image.width), height: CGFloat(image.height)))
            return (data[0], data[1], data[2])
        }
        // Inside the box around the narrow glyph, outside the glyph itself.
        let box = CGPoint(x: 56, y: 30)
        let red = pixel(NoteConnectorStyle(label: "i", labelBackground: Color(red: 1, green: 0, blue: 0)), at: box)
        #expect(red.map { $0.r > 200 && $0.g < 60 && $0.b < 60 } == true, "\(String(describing: red))")
        let none = pixel(NoteConnectorStyle(label: "i", labelBackground: nil), at: box)
        #expect(none.map { $0.r < 30 && $0.g < 30 && $0.b < 30 } == true, "\(String(describing: none))")
        let label = RenderSnapshot.ConnectorLabel(text: "x", point: .zero, style: NoteConnectorStyle(color: .blue, label: "x", labelFont: .title, labelColor: .green))
        #expect(label.font == .title && label.color == .green)
        #expect(RenderSnapshot.ConnectorLabel(text: "x", point: .zero, style: NoteConnectorStyle(color: .blue, label: "x")).color == .blue, "the line color by default")
    }

    @Test("The label sits on the middle segment by default, on the longest one when asked", .timeLimit(.minutes(1)))
    func labelPlacement() {
        let start = ConnectorGeometry.End(point: CGPoint(x: 0, y: 0), direction: CGVector(dx: 1, dy: 0))
        let end = ConnectorGeometry.End(point: CGPoint(x: 230, y: 0), direction: CGVector(dx: -1, dy: 0))
        // Segments of 10, 20 and 200.
        let joints = [NoteJoint(CGPoint(x: 10, y: 0)), NoteJoint(CGPoint(x: 30, y: 0))]
        let middle = ConnectorGeometry.shape(from: start, through: joints, to: end, style: NoteConnectorStyle(route: .straight))
        #expect(middle.labelPoint == CGPoint(x: 20, y: 0))
        let longest = ConnectorGeometry.shape(from: start, through: joints, to: end, style: NoteConnectorStyle(route: .straight, labelPlacement: .longestSegment))
        #expect(longest.labelPoint == CGPoint(x: 130, y: 0))
        let curved = ConnectorGeometry.shape(from: start, through: joints, to: end, style: NoteConnectorStyle(route: .curved, labelPlacement: .longestSegment))
        #expect(curved.labelPoint.x > 30 && curved.labelPoint.x < 230, "on the curve over its longest chord: \(curved.labelPoint)")
    }

    @Test("A curve's controls reach max(minimum, length × factor) along the ends' directions", .timeLimit(.minutes(1)))
    func curvature() {
        func controls(_ curvature: NoteConnectorStyle.Curvature, length: CGFloat) -> (CGPoint, CGPoint)? {
            let start = ConnectorGeometry.End(point: .zero, direction: CGVector(dx: 1, dy: 0))
            let end = ConnectorGeometry.End(point: CGPoint(x: length, y: 0), direction: CGVector(dx: -1, dy: 0))
            var result: (CGPoint, CGPoint)?
            ConnectorGeometry.shape(from: start, to: end, style: NoteConnectorStyle(route: .curved, curvature: curvature)).line.forEach { element in
                if case .curve(_, let c0, let c1) = element { result = (c0, c1) }
            }
            return result
        }
        #expect(controls(.standard, length: 100).map { $0.0 == CGPoint(x: 35, y: 0) && $0.1 == CGPoint(x: 65, y: 0) } == true)
        #expect(controls(.standard, length: 40).map { $0.0 == CGPoint(x: 24, y: 0) } == true, "the minimum")
        let wide = NoteConnectorStyle.Curvature(minimum: 50, factor: 0.4)
        #expect(controls(wide, length: 100).map { $0.0 == CGPoint(x: 50, y: 0) && $0.1 == CGPoint(x: 50, y: 0) } == true)
        #expect(controls(wide, length: 300).map { $0.0 == CGPoint(x: 120, y: 0) } == true)
    }

    @Test("A screen-sized label keeps its size at every zoom; a world label scales with it", .timeLimit(.minutes(1)))
    func screenSizedLabel() {
        // Red at a screen point 12 points right of a label centered at screen (60, 30),
        // drawn at zoom 2: inside the box of a label that scales, outside one that does not.
        func red(scales: Bool) -> Bool? {
            let style = NoteConnectorStyle(label: "i", labelBackground: Color(red: 1, green: 0, blue: 0), labelScalesWithZoom: scales)
            let snapshot = RenderSnapshot(
                viewport: Viewport(offset: .zero, zoom: 2), connectorStrokes: [], connectorFills: [],
                connectorLabels: [.init(text: "i", point: CGPoint(x: 30, y: 15), style: style)],
                chunks: [], interaction: nil, layerFrames: [], placeholders: [], placeholderColor: .clear,
                placeholderCornerRadius: 0, decoration: nil
            )
            let renderer = ImageRenderer(content: Canvas { context, _ in NoteRenderer.draw(snapshot, in: &context) }
                .frame(width: 120, height: 60).background(Color.black))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            var data = [UInt8](repeating: 0, count: 4)
            guard let bitmap = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.draw(image, in: CGRect(x: -72, y: -(CGFloat(image.height) - 1 - 30), width: CGFloat(image.width), height: CGFloat(image.height)))
            return data[0] > 200 && data[1] < 60
        }
        #expect(red(scales: true) == true, "a world label's box is twice as wide at zoom 2")
        #expect(red(scales: false) == false, "a screen-sized label's box keeps its width")
        #expect(RenderSnapshot.ConnectorLabel(text: "x", point: .zero, style: NoteConnectorStyle(label: "x")).scalesWithZoom, "scales by default")
    }

    @Test("A screen-sized line keeps its width at every zoom; a world line scales with it", .timeLimit(.minutes(1)))
    func screenSizedLine() {
        // A horizontal line at screen y 30 drawn at zoom 2 with width 2: a world line is 4
        // points wide (covers y 31.5), a screen-sized one 2 (does not).
        func red(scales: Bool) -> Bool? {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: 15))
            line.addLine(to: CGPoint(x: 60, y: 15))
            let snapshot = RenderSnapshot(
                viewport: Viewport(offset: .zero, zoom: 2),
                connectorStrokes: [.init(path: line, color: Color(red: 1, green: 0, blue: 0), lineWidth: 2, dash: [], scalesWithZoom: scales)],
                connectorFills: [], connectorLabels: [],
                chunks: [], interaction: nil, layerFrames: [], placeholders: [], placeholderColor: .clear,
                placeholderCornerRadius: 0, decoration: nil
            )
            let renderer = ImageRenderer(content: Canvas { context, _ in NoteRenderer.draw(snapshot, in: &context) }
                .frame(width: 120, height: 60).background(Color.black))
            renderer.scale = 4
            guard let image = renderer.cgImage else { return nil }
            var data = [UInt8](repeating: 0, count: 4)
            guard let bitmap = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            // Screen point (60, 31.5) at scale 4.
            bitmap.draw(image, in: CGRect(x: -240, y: -(CGFloat(image.height) - 1 - 126), width: CGFloat(image.width), height: CGFloat(image.height)))
            return data[0] > 200
        }
        #expect(red(scales: true) == true, "4 points wide at zoom 2")
        #expect(red(scales: false) == false, "2 points wide at every zoom")
    }

    @Test("An open arrow is two strokes at the end, at most the last segment long, at a constant screen size for a screen-sized line", .timeLimit(.minutes(1)))
    func openArrow() {
        let start = ConnectorGeometry.End(point: .zero, direction: nil)
        let end = ConnectorGeometry.End(point: CGPoint(x: 100, y: 0), direction: nil)
        let shape = ConnectorGeometry.shape(from: start, through: [NoteJoint(CGPoint(x: 96, y: 0))], to: end, style: NoteConnectorStyle(route: .straight, targetMark: .openArrow))
        #expect(shape.openArrows == [ConnectorGeometry.OpenArrow(tip: CGPoint(x: 100, y: 0), direction: CGVector(dx: 1, dy: 0), reach: 4)])
        #expect(shape.marks.isEmpty, "not a filled mark")
        let capped = ConnectorGeometry.openArrowPath(shape.openArrows[0], length: 9).boundingRect
        #expect(abs(capped.minX - 96) < 0.001 && abs(capped.height - 4.4) < 0.001, "capped at the 4-unit segment: \(capped)")
        // Drawn at zoom 2 toward screen (120, 30): leftmost red pixel at 120 - 9 for a
        // screen-sized line, 120 - 18 for a world line.
        func leftmost(scales: Bool) -> CGFloat? {
            var line = Path()
            line.move(to: CGPoint(x: 10, y: 15))
            line.addLine(to: CGPoint(x: 60, y: 15))
            let arrow = ConnectorGeometry.OpenArrow(tip: CGPoint(x: 60, y: 15), direction: CGVector(dx: 1, dy: 0), reach: 50)
            let snapshot = RenderSnapshot(
                viewport: Viewport(offset: .zero, zoom: 2),
                connectorStrokes: [.init(path: line, color: Color(red: 1, green: 0, blue: 0), lineWidth: 1, dash: [], scalesWithZoom: scales, openArrows: [arrow])],
                connectorFills: [], connectorLabels: [],
                chunks: [], interaction: nil, layerFrames: [], placeholders: [], placeholderColor: .clear,
                placeholderCornerRadius: 0, decoration: nil
            )
            let renderer = ImageRenderer(content: Canvas { context, _ in NoteRenderer.draw(snapshot, in: &context) }
                .frame(width: 140, height: 60).background(Color.black))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            let width = image.width, height = image.height
            var data = [UInt8](repeating: 0, count: width * height * 4)
            guard let bitmap = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            // Rows off the line (screen y 36 and below): only the arrow's wing is there.
            var left: Int?
            for row in 0..<height where row <= height - 1 - 34 {
                for column in 0..<width where data[(row * width + column) * 4] > 120 {
                    left = min(left ?? column, column)
                }
            }
            return left.map(CGFloat.init)
        }
        let screen = leftmost(scales: false), world = leftmost(scales: true)
        #expect(screen.map { abs($0 - 111) <= 2 } == true, "screen-sized: \(String(describing: screen))")
        #expect(world.map { abs($0 - 102) <= 2 } == true, "world: \(String(describing: world))")
    }

    @Test("The index rebuilds bounds when only a connector's curvature or screen sizing changes", .timeLimit(.minutes(1)))
    func boundsFollowStyle() {
        let contents = Self.contents(["a": CGRect(x: 0, y: 0, width: 50, height: 50), "b": CGRect(x: 300, y: 0, width: 50, height: 50)])
        let index = ConnectorIndex<String>(cellSize: 512)
        let connection = NoteConnection(source: NoteEndpoint("a"), target: NoteEndpoint("b"))
        index.sync([ConnectorRecord(id: "ab", connection: connection, style: NoteConnectorStyle())], contents: contents, cellSize: 512)
        // Far above the route: outside the standard margin, inside a strong curve's.
        let probe = CGRect(x: 150, y: -400, width: 10, height: 10)
        #expect(index.positions(intersecting: probe).isEmpty)
        let strong = NoteConnectorStyle(curvature: NoteConnectorStyle.Curvature(minimum: 500, factor: 0))
        index.sync([ConnectorRecord(id: "ab", connection: connection, style: strong)], contents: contents, cellSize: 512)
        #expect(index.positions(intersecting: probe) == [0], "curvature widens the bounds")
        let screenLine = NoteConnectorStyle(lineWidth: 50, lineScalesWithZoom: false)
        index.sync([ConnectorRecord(id: "ab", connection: connection, style: NoteConnectorStyle(lineWidth: 50))], contents: contents, cellSize: 512)
        #expect(index.positions(intersecting: probe).isEmpty)
        index.sync([ConnectorRecord(id: "ab", connection: connection, style: screenLine)], contents: contents, cellSize: 512)
        #expect(index.positions(intersecting: probe) == [0], "a screen-sized line is counted at the lowest zoom")
    }

    @Test("Declared ports resolve and scale with the frame; standard ports always exist", .timeLimit(.minutes(1)))
    func ports() {
        let registry = PortRegistry<String>()
        registry.declare("t", ports: [NotePort("row-0-trailing", position: CGPoint(x: 100, y: 10), direction: .trailing)], size: CGSize(width: 100, height: 40))
        let frame = CGRect(x: 10, y: 20, width: 200, height: 80)
        #expect(registry.resolve("t", port: "row-0-trailing", frame: frame)?.point == CGPoint(x: 210, y: 40))
        #expect(registry.resolve("t", port: NotePort.top, frame: frame)?.point == CGPoint(x: 110, y: 20))
        #expect(registry.resolve("t", port: "nope", frame: frame) == nil)
        #expect(registry.ports(of: "t", frame: frame).map(\.name) == ["top", "bottom", "leading", "trailing", "row-0-trailing"])
    }

    // MARK: - Machine (K-1..K-3)

    typealias Machine = InteractionMachine<String>

    @Test("A port press starts a connection only for the only selected connectable content (K-1)", .timeLimit(.minutes(1)))
    func pressPort() {
        var machine = Machine()
        #expect(machine.pressPort(NoteEndpoint("a", port: "trailing"), at: .zero, isConnectable: true, selection: ["a", "b"], editing: nil).isEmpty)
        #expect(machine.pressPort(NoteEndpoint("a"), at: .zero, isConnectable: false, selection: ["a"], editing: nil).isEmpty)
        let effects = machine.pressPort(NoteEndpoint("a"), at: .zero, isConnectable: true, selection: ["a"], editing: "b")
        #expect(effects == [.setEditing(nil), .event(.began(.connect("a")))])
        #expect(machine.isActive)
    }

    @Test("Release connects once to a present, accepted target and otherwise emits nothing (K-2)", .timeLimit(.minutes(1)))
    func release() {
        func run(target: Machine.ConnectTarget?, present: Set<String> = ["a", "b"]) -> [Machine.Effect] {
            var machine = Machine()
            _ = machine.pressPort(NoteEndpoint("a", port: "trailing"), at: .zero, isConnectable: true, selection: ["a"], editing: nil)
            machine.move(to: CGPoint(x: 10, y: 0), contents: { _ in [] }, connectTarget: { _, _ in target })
            let effects = machine.release(selection: ["a"], isPresent: { present.contains($0) })
            #expect(!machine.isActive)
            return effects
        }
        let accepted = Machine.ConnectTarget(endpoint: NoteEndpoint("b", port: "leading"), accepted: true)
        #expect(run(target: accepted) == [
            .edit(.connect(NoteConnection(source: NoteEndpoint("a", port: "trailing"), target: NoteEndpoint("b", port: "leading")))),
            .event(.ended(.connect("a"), committed: true)),
        ])
        // Stage 3e CN-4: a refused, present target is reported as rejected.
        #expect(run(target: Machine.ConnectTarget(endpoint: NoteEndpoint("b"), accepted: false)) == [
            .reject(NoteConnection(source: NoteEndpoint("a", port: "trailing"), target: NoteEndpoint("b"))),
            .event(.ended(.connect("a"), committed: false)),
        ])
        #expect(run(target: nil) == [.event(.ended(.connect("a"), committed: false))])
        #expect(run(target: accepted, present: ["a"]) == [.event(.ended(.connect("a"), committed: false))])
    }

    @Test("The source disappearing or being edited cancels; the target disappearing clears it (K-3)", .timeLimit(.minutes(1)))
    func leave() {
        var machine = Machine()
        _ = machine.pressPort(NoteEndpoint("a"), at: .zero, isConnectable: true, selection: ["a"], editing: nil)
        machine.move(to: .zero, contents: { _ in [] }, connectTarget: { _, _ in .init(endpoint: NoteEndpoint("b"), accepted: true) })
        #expect(machine.appDataChanged { $0 == "a" ? .zero : nil }.isEmpty)
        if case .connect(let connect) = machine.mode {
            #expect(connect.target == nil && !connect.accepted)
        } else {
            Issue.record("still connecting")
        }
        #expect(machine.appDataChanged { _ in nil } == [.event(.ended(.connect("a"), committed: false))])
        #expect(!machine.isActive)

        _ = machine.pressPort(NoteEndpoint("a"), at: .zero, isConnectable: true, selection: ["a"], editing: nil)
        #expect(machine.editingChanged(to: "a") == [.event(.ended(.connect("a"), committed: false))])
    }

    @Test("A connector press selects it, or toggles it when additive", .timeLimit(.minutes(1)))
    func pressConnector() {
        let machine = Machine()
        #expect(machine.pressConnector("k", additive: false, selection: ["a"], editing: nil) == [.select(["k"])])
        #expect(machine.pressConnector("k", additive: true, selection: ["a"], editing: nil) == [.select(["a", "k"])])
        #expect(machine.pressConnector("k", additive: true, selection: ["a", "k"], editing: "x") == [.setEditing(nil), .select(["a"])])
        #expect(machine.pressConnector("k", additive: false, selection: ["k"], editing: nil).isEmpty)
    }
}
