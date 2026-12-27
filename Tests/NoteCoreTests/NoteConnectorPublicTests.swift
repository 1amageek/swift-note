import NoteCore
import SwiftUI
import Testing

/// Exercises modifier inference and geometry through the public API (A-8).
@Suite("Public connector declarations")
@MainActor
struct NoteConnectorPublicTests {
    /// A client model without helper properties for inference.
    private struct Link: Identifiable {
        let id: String
        let connection: NoteConnection<String>
        let title: String?

        /// A dynamic value accessible through a key path.
        var width: CGFloat { title == nil ? 1 : 3 }
    }

    /// Two links requiring opposite branches of each resolver.
    private let links = [
        Link(id: "ab", connection: .init(source: .init("a"), target: .init("b")), title: "First"),
        Link(id: "bc", connection: .init(source: .init("b"), target: .init("c")), title: nil)
    ]

    /// Optional comparisons and shorthand members compose in a single label chain.
    @Test func inlineLabels() {
        let content = NoteConnectors(links, connection: \.connection, label: \.title)
            .labelFont { $0.title == nil ? .body : .title }
            .labelColor { $0.title == nil ? nil : .red }
            .labelBackground { $0.title == nil ? nil : .blue }
            .labelPlacement { $0.title == nil ? .middleSegment : .longestSegment }
        #expect(content.resolvedStyle(for: links[0]) == NoteConnectorStyle(
            label: "First", labelFont: .title, labelColor: .red, labelBackground: .blue,
            labelPlacement: .longestSegment))
        #expect(content.resolvedStyle(for: links[1]) == NoteConnectorStyle(
            labelFont: .body, labelBackground: nil, labelPlacement: .middleSegment))
    }

    /// Numeric literals and mark names infer their types in the same chain.
    @Test func inlinePath() {
        let content = NoteConnectors(links, connection: \.connection, label: \.title)
            .route(.orthogonal)
            .cornerRadius { $0.title == nil ? 0 : 8 }
            .lineWidth { $0.title == nil ? 2 : 1 }
            .dashSpeed { $0.title == nil ? 30 : 0 }
            .sourceMark { $0.title == nil ? .none : .dot }
            .targetMark { $0.title == nil ? .arrow : .openArrow }
        #expect(content.resolvedStyle(for: links[0]) == NoteConnectorStyle(
            route: .orthogonal, cornerRadius: 8, lineWidth: 1, sourceMark: .dot, targetMark: .openArrow, label: "First"))
        #expect(content.resolvedStyle(for: links[1]) == NoteConnectorStyle(
            route: .orthogonal, lineWidth: 2, dashSpeed: 30, sourceMark: .none, targetMark: .arrow))
    }

    /// Resolvers also accept function references, key paths and conditional expressions.
    @Test func resolverForms() {
        func color(for link: Link) -> Color { link.title == nil ? .red : .green }
        let content = NoteConnectors(links, connection: \.connection)
            .lineWidth(by: \.width)
            .stroke(by: color(for:))
            .labelColor { link in
                if link.title == nil { nil } else { .blue }
            }
            .targetMark { link in
                switch link.title {
                case nil: .arrow
                case "First": .dot
                default: .none
                }
            }
        #expect(content.resolvedStyle(for: links[0]) == NoteConnectorStyle(
            color: .green, lineWidth: 3, targetMark: .dot, labelColor: .blue))
        #expect(content.resolvedStyle(for: links[1]) == NoteConnectorStyle(
            color: .red, lineWidth: 1, targetMark: .arrow))
    }

    /// External geometry evaluates only the requested link and sees current resolver inputs.
    @Test func geometry() {
        var reads: [String] = []
        var width: CGFloat = 3
        let content = NoteConnectors([Link](), connection: \.connection, label: \.title)
            .route(.straight)
            .lineWidth { link in
                reads.append(link.id)
                return width
            }
            .labelPlacement(.longestSegment)
        let style = content.resolvedStyle(for: links[0])
        #expect(reads == ["ab"])
        #expect(style.lineWidth == 3)
        let geometry = NoteConnectorGeometry(from: .init(point: .zero),
            through: [NoteJoint(CGPoint(x: 20, y: 0))], to: .init(point: CGPoint(x: 100, y: 0)), style: style)
        #expect(geometry.labelPoint == CGPoint(x: 60, y: 0))
        width = 5
        #expect(content.resolvedStyle(for: links[1]).lineWidth == 5)
        #expect(reads == ["ab", "bc"])
    }
}
