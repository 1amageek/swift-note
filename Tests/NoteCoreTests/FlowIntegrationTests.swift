#if os(macOS)
import AppKit
import NoteFlow
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Flow ports and rules in a real `Note` (Flow F1, NoteCore K-1 handles).
    @Suite("Flow (integration)")
    @MainActor
    struct FlowIntegrationTests {

        struct Node: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        struct Edge: Identifiable, Hashable {
            let id: String
            var connection: NoteConnection<String>
        }

        @MainActor
        @Observable
        final class Graph {
            var nodes = [
                Node(id: "a", frame: CGRect(x: 40, y: 60, width: 120, height: 60)),
                Node(id: "b", frame: CGRect(x: 300, y: 60, width: 120, height: 60)),
                Node(id: "c", frame: CGRect(x: 300, y: 200, width: 120, height: 60)),
            ]
            var edges: [Edge] = []
            var selection: Set<String> = []
            var connects: [NoteConnection<String>] = []
            let rule = FlowConnectionRule(maximumPerInput: 1)

            static func kind(_ endpoint: NoteEndpoint<String>) -> FlowPortKind? {
                endpoint.port == "in" ? .input : endpoint.port == "out" ? .output : nil
            }

            func apply(_ edit: NoteEdit<String>) {
                guard case .connect(let connection) = edit, let normalized = rule.normalized(connection, portKind: Self.kind) else { return }
                connects.append(normalized)
                edges.append(Edge(id: "e\(edges.count)", connection: normalized))
            }
        }

        struct GraphView: View {
            @Bindable var graph: Graph
            var body: some View {
                Note(selection: $graph.selection) {
                    NoteContents(graph.nodes, frame: \.frame) { _ in
                        RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.9))
                            .flowPorts([.input(), .output()])
                    }
                    .connectable { _ in true }
                    NoteConnectors(graph.edges, connection: \.connection)
                }
                .flowConnectionRule(graph.rule, connections: graph.edges.map(\.connection), portKind: Graph.kind)
                .onNoteEdit { graph.apply($0) }
            }
        }

        static let size = CGSize(width: 480, height: 320)

        static func makeWindow(_ graph: Graph) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: GraphView(graph: graph))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.5, in: window) { false }
            return window
        }

        static func drag(from start: CGPoint, to end: CGPoint, in window: NSWindow) {
            NoteConnectorIntegrationTests.press(start, moveTo: end, in: window)
            NoteConnectorIntegrationTests.release(end, in: window)
        }

        // Handles sit inside the node, 6 points from the side (diameter 10, inset 6).
        static let aOut = CGPoint(x: 154, y: 90)
        static let bIn = CGPoint(x: 306, y: 90)
        static let cIn = CGPoint(x: 306, y: 230)
        static let bOut = CGPoint(x: 414, y: 90)

        @Test("A drag from an unselected node's output handle to an input handle connects output → input", .timeLimit(.minutes(1)))
        func outputToInput() {
            let graph = Graph()
            let window = Self.makeWindow(graph)
            defer { window.close() }
            #expect(graph.selection.isEmpty)
            Self.drag(from: Self.aOut, to: Self.bIn, in: window)
            #expect(graph.connects == [NoteConnection(source: NoteEndpoint("a", port: "out"), target: NoteEndpoint("b", port: "in"))])
            #expect(graph.nodes[0].frame.minX == 40, "the node did not move")
        }

        @Test("A drag from an input to an output is stored reversed; output → output and a full input are refused", .timeLimit(.minutes(1)))
        func ruleApplies() {
            let graph = Graph()
            let window = Self.makeWindow(graph)
            defer { window.close() }
            Self.drag(from: Self.cIn, to: Self.aOut, in: window)
            #expect(graph.connects == [NoteConnection(source: NoteEndpoint("a", port: "out"), target: NoteEndpoint("c", port: "in"))])
            Self.drag(from: Self.aOut, to: Self.bOut, in: window)
            #expect(graph.connects.count == 1, "output → output is refused")
            Self.drag(from: Self.bOut, to: Self.cIn, in: window)
            #expect(graph.connects.count == 1, "c's input already has its one connection")
        }
    }
}
#endif
