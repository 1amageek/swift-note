import SwiftUI
import Testing
@testable import NoteCore

/// Connector declarations resolve their own attributes at collection time (A-7).
@Suite("Connector modifiers")
@MainActor
struct NoteConnectorModifierTests {
    /// A link with both optional and required label sources.
    private struct Link: Identifiable {
        let id: String
        let connection: NoteConnection<String>
        let title: String?

        /// Whether this link has no title.
        var isUntitled: Bool { title == nil }
    }

    /// Two routes with different labels and endpoints.
    private let links = [
        Link(id: "ab", connection: .init(source: .init("a"), target: .init("b")), title: "First"),
        Link(id: "bc", connection: .init(source: .init("b"), target: .init("c"),
                                        joints: [NoteJoint(CGPoint(x: 20, y: 10))]), title: nil)
    ]

    /// Runs the actual declaration boundary used by the note.
    private func records(_ content: some NoteContent<String>) -> [ConnectorRecord<String>] {
        var declaration = NoteDeclaration<String>()
        content._declare(into: &declaration)
        return declaration.connectors
    }

    /// The public example matches the legacy style and keeps its geometry inputs.
    @Test func example() {
        let content = NoteConnectors(links, connection: \.connection, label: \.title)
            .route { $0.connection.joints.isEmpty ? .curved : .straight }
            .curvature(minimum: 50, factor: 0.4)
            .stroke(.gray, lineWidth: 1.5)
            .dash([5, 5], speed: 30)
            .targetMark(.openArrow)
            .labelBackground(Color(white: 0.95))
            .labelPlacement(.longestSegment)
            .labelScale(.screen)
            .lineScale(.screen)
        let actual = records(content)
        #expect(actual.map(\.id) == links.map(\.id))
        #expect(actual.map(\.connection) == links.map(\.connection))
        for (record, link) in zip(actual, links) {
            let expected = NoteConnectorStyle(
                route: link.id == "ab" ? .curved : .straight, color: .gray, lineWidth: 1.5,
                dash: [5, 5], dashSpeed: 30, targetMark: .openArrow, label: link.title,
                labelBackground: Color(white: 0.95), labelPlacement: .longestSegment,
                labelScalesWithZoom: false, curvature: .init(minimum: 50, factor: 0.4), lineScalesWithZoom: false
            )
            #expect(record.style == expected)
        }
    }

    /// Values and per-element resolvers compose independently and stay lazy.
    @Test func overrides() {
        var visited: [String] = []
        let base = NoteConnectors(links, connection: \.connection, label: \.id)
            .stroke(.blue, lineWidth: 3)
            .dash([1, 2], speed: -8)
            .labelColor(.green)
            .labelScale(.screen)
        let copy = base
            .stroke { _ in Issue.record("Overridden resolver ran"); return .red }
            .stroke { link in
                visited.append(link.id)
                return link.id == "ab" ? .gray : .blue
            }
            .dash { $0.isUntitled ? [] : [4, 6] }
            .labelColor(nil)
            .labelBackground(nil)
            .lineScale(.screen)
            .labelScale(.world)
        #expect(visited.isEmpty)
        let result = records(copy).map(\.style)
        #expect(visited == ["ab", "bc"])
        #expect(result.map(\.color) == [.gray, .blue])
        #expect(result.map(\.label) == ["ab", "bc"])
        #expect(result.map(\.dash) == [[4, 6], []])
        #expect(result.allSatisfy { $0.lineWidth == 3 && $0.dashSpeed == -8 && $0.labelBackground == nil
            && $0.labelColor == nil && !$0.lineScalesWithZoom && $0.labelScalesWithZoom })
        let original = records(base).map(\.style)
        #expect(original.allSatisfy { $0.color == .blue && $0.dash == [1, 2] && $0.labelColor == .green
            && $0.labelBackground == .white && $0.lineScalesWithZoom && !$0.labelScalesWithZoom })
    }

    /// Each dynamic field uses the current element and the initializer's numeric rules.
    @Test func dynamicAttributes() {
        let path = NoteConnectors(links, connection: \.connection)
            .route(.orthogonal)
            .cornerRadius { $0.isUntitled ? -CGFloat.infinity : 8 }
            .lineWidth { $0.isUntitled ? 2 : 1 }
            .dashSpeed { $0.isUntitled ? CGFloat.nan : -5 }
            .sourceMark { $0.isUntitled ? .none : .dot }
            .targetMark { $0.isUntitled ? .arrow : .openArrow }
        let labeled = path
            .labelFont { $0.isUntitled ? .body : .title }
            .labelColor { $0.isUntitled ? nil : .red }
            .labelBackground { $0.isUntitled ? nil : .blue }
            .labelPlacement { $0.isUntitled ? .middleSegment : .longestSegment }
        let content = labeled
            .labelScale { $0.isUntitled ? .screen : .world }
            .lineScale { $0.isUntitled ? .world : .screen }
            .curvature { .init(minimum: $0.isUntitled ? -1 : 20, factor: 0.5) }
        let styles = records(content).map(\.style)
        let first = NoteConnectorStyle(route: .orthogonal, cornerRadius: 8, lineWidth: 1, dashSpeed: -5,
            sourceMark: .dot, targetMark: .openArrow, labelFont: .title, labelColor: .red, labelBackground: .blue,
            labelPlacement: .longestSegment, curvature: .init(minimum: 20, factor: 0.5), lineScalesWithZoom: false)
        let second = NoteConnectorStyle(route: .orthogonal, lineWidth: 2, labelFont: .body,
            labelBackground: nil, labelScalesWithZoom: false, curvature: .init(minimum: 0, factor: 0.5))
        #expect(styles == [first, second])
    }

    /// Existing clients can provide a base style for geometry and rendering.
    @Test func compatibility() {
        let plain = NoteConnectors(links, connection: \.connection)
        #expect(records(plain).allSatisfy { $0.style == NoteConnectorStyle() })
        let existing = NoteConnectors(links, connection: \.connection) { link in
            NoteConnectorStyle(color: .orange, lineWidth: 3, label: link.title)
        }
        let changed = existing.cornerRadius(-5).lineWidth(4).dashSpeed(.infinity)
            .sourceMark(.arrow).labelFont(.body).labelBackground(nil)
        #expect(records(existing).allSatisfy { $0.style.lineWidth == 3 })
        let expected = links.map { NoteConnectorStyle(color: .orange, lineWidth: 4, sourceMark: .arrow,
            label: $0.title, labelFont: .body, labelBackground: nil) }
        #expect(records(changed).map(\.style) == expected)
        #expect(records(NoteConnectors([Link](), connection: \.connection).stroke(.red)).isEmpty)
    }
}
