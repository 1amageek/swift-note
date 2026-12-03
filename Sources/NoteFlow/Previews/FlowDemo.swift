#if DEBUG
import NoteCore
import Observation
import SwiftUI

/// A data pipeline built with Flow on a note: nodes with input and output handles,
/// edges created by dragging from a handle (output → input, no duplicates, one edge per
/// input), selection, deletion, joints and undo. The app owns every value.
@MainActor
@Observable
final class FlowDemoGraph {

    struct Node: Identifiable, Hashable {
        let id: String
        var frame: CGRect
        var title: String
        var symbol: String
        var tint: Color
        var inputs: Bool
        var outputs: Bool

        var ports: [FlowPort] {
            (inputs ? [FlowPort.input()] : []) + (outputs ? [FlowPort.output()] : [])
        }
    }

    struct Edge: Identifiable, Hashable {
        let id: String
        var connection: NoteConnection<String>
    }

    var nodes: [Node] = [
        Node(id: "webhook", frame: CGRect(x: 40, y: 160, width: 160, height: 56), title: "Webhook", symbol: "bolt.fill", tint: .orange, inputs: false, outputs: true),
        Node(id: "auth", frame: CGRect(x: 260, y: 160, width: 160, height: 56), title: "Auth", symbol: "lock.fill", tint: .indigo, inputs: true, outputs: true),
        Node(id: "parse", frame: CGRect(x: 480, y: 70, width: 160, height: 56), title: "Parse JSON", symbol: "curlybraces", tint: .teal, inputs: true, outputs: true),
        Node(id: "cache", frame: CGRect(x: 480, y: 250, width: 160, height: 56), title: "Cache", symbol: "tray.full.fill", tint: .gray, inputs: true, outputs: true),
        Node(id: "store", frame: CGRect(x: 700, y: 70, width: 160, height: 56), title: "Store", symbol: "internaldrive.fill", tint: .green, inputs: true, outputs: false),
        Node(id: "notify", frame: CGRect(x: 700, y: 250, width: 160, height: 56), title: "Notify", symbol: "bell.fill", tint: .pink, inputs: true, outputs: false),
    ]
    var edges: [Edge] = []
    var selection: Set<String> = []
    var lastEvent = "Drag from a filled (output) handle to a hollow (input) handle"
    @ObservationIgnored var undoManager: UndoManager?
    let rule = FlowConnectionRule(maximumPerInput: 1)
    private var nextEdge = 0

    init() {
        for (source, target) in [("webhook", "auth"), ("auth", "parse"), ("parse", "store")] {
            edges.append(edge(from: source, to: target))
        }
    }

    private func edge(from source: String, to target: String, joints: [NoteJoint] = []) -> Edge {
        nextEdge += 1
        return Edge(id: "edge-\(nextEdge)", connection: NoteConnection(
            source: NoteEndpoint(source, port: "out"), target: NoteEndpoint(target, port: "in"), joints: joints
        ))
    }

    static func portKind(_ endpoint: NoteEndpoint<String>) -> FlowPortKind? {
        switch endpoint.port {
        case "in": .input
        case "out": .output
        default: nil
        }
    }

    func apply(_ edit: NoteEdit<String>) {
        switch edit {
        case .move(let changes, let routes, _):
            setGeometry(frames: Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0.after) }),
                        joints: Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0.after) }), actionName: "Move")
            lastEvent = "Moved \(changes.count) node\(changes.count == 1 ? "" : "s")"
        case .arrange(let changes, let routes):
            setGeometry(frames: Dictionary(uniqueKeysWithValues: changes.map { ($0.id, $0.after) }),
                        joints: Dictionary(uniqueKeysWithValues: routes.map { ($0.id, $0.after) }), actionName: "Arrange")
            lastEvent = "Arranged \(changes.count) node\(changes.count == 1 ? "" : "s")"
        case .resize(let change), .autoResize(let change):
            setGeometry(frames: [change.id: change.after], joints: [:], actionName: "Resize")
        case .fitSlots:
            break // The demo's nodes hold nothing.
        case .reroute(let change):
            setGeometry(frames: [:], joints: [change.id: change.after], actionName: "Edit Joints")
            lastEvent = "Edited joints"
        case .connect(let connection):
            guard let normalized = rule.normalized(connection, portKind: Self.portKind) else { return }
            let new = Edge(id: "edge-\(UUID().uuidString.prefix(6))", connection: normalized)
            setEdges(edges + [new], actionName: "Connect")
            lastEvent = "Connected \(normalized.source.content) → \(normalized.target.content)"
        case .delete(let ids):
            let removed = Set(ids)
            let attached = edges.filter { removed.contains($0.connection.source.content) || removed.contains($0.connection.target.content) }
            let keptNodes = nodes.filter { !removed.contains($0.id) }
            setNodes(keptNodes, edges: edges.filter { !removed.contains($0.id) && !attached.contains($0) }, actionName: "Delete")
            selection.subtract(removed)
            lastEvent = "Deleted \(ids.count)"
        }
    }

    // MARK: - Undoable primitives

    private func setGeometry(frames: [String: CGRect], joints: [String: [NoteJoint]], actionName: String) {
        var previousFrames: [String: CGRect] = [:]
        var previousJoints: [String: [NoteJoint]] = [:]
        for (id, frame) in frames {
            guard let index = nodes.firstIndex(where: { $0.id == id }) else { continue }
            previousFrames[id] = nodes[index].frame
            nodes[index].frame = frame
        }
        for (id, value) in joints {
            guard let index = edges.firstIndex(where: { $0.id == id }) else { continue }
            previousJoints[id] = edges[index].connection.joints
            edges[index].connection.joints = value
        }
        register(actionName) { $0.setGeometry(frames: previousFrames, joints: previousJoints, actionName: actionName) }
    }

    private func setEdges(_ value: [Edge], actionName: String) {
        let previous = edges
        edges = value
        register(actionName) { $0.setEdges(previous, actionName: actionName) }
    }

    private func setNodes(_ value: [Node], edges newEdges: [Edge], actionName: String) {
        let previous = (nodes, edges)
        nodes = value
        edges = newEdges
        register(actionName) { $0.setNodes(previous.0, edges: previous.1, actionName: actionName) }
    }

    private func register(_ actionName: String, _ undo: @escaping @MainActor (FlowDemoGraph) -> Void) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { graph in MainActor.assumeIsolated { undo(graph) } }
        undoManager.setActionName(actionName)
    }
}

struct FlowDemoView: View {
    @State private var graph = FlowDemoGraph()
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            Note(selection: $graph.selection) {
                NoteContents(graph.nodes, frame: \.frame) { node in
                    FlowDemoNode(node: node)
                        .flowPorts(node.ports, color: node.tint)
                }
                .connectable { _ in true }
                .resizeRule { _ in .fixed }
                NoteConnectors(graph.edges, connection: \.connection) { _ in
                    NoteConnectorStyle(route: .curved, color: Color(white: 0.45), lineWidth: 2)
                }
            }
            .flowConnectionRule(graph.rule, connections: graph.edges.map(\.connection), portKind: FlowDemoGraph.portKind)
            .onNoteEdit { graph.apply($0) }
            .background(Color(white: 0.97))
            Divider()
            HStack {
                Text(graph.lastEvent).font(.caption.weight(.medium))
                Spacer()
                Text("\(graph.nodes.count) nodes · \(graph.edges.count) edges · one edge per input")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button("Undo", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .keyboardShortcut("z", modifiers: .command)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.bar)
        }
        .onChange(of: undoManager, initial: true) { _, manager in graph.undoManager = manager }
    }
}

private struct FlowDemoNode: View {
    let node: FlowDemoGraph.Node
    @Environment(\.isNoteSelected) private var isSelected

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: node.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(node.tint, in: RoundedRectangle(cornerRadius: 7))
            // The card is white in both appearances, so the title is fixed too.
            Text(node.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(white: 0.1))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(.white)
                .shadow(color: .black.opacity(isSelected ? 0.2 : 0.1), radius: isSelected ? 6 : 2, y: 1)
        }
    }
}

#Preview("Flow") {
    FlowDemoView()
        .frame(minWidth: 920, minHeight: 420)
}
#endif
