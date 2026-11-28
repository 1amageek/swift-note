import NoteCore
import SwiftUI

/// Declares a node's flow ports to the surrounding note as handles and draws them.
struct FlowPortsModifier: ViewModifier {
    let ports: [FlowPort]
    let color: Color
    let diameter: CGFloat

    @Environment(\.noteContentPorts) private var declarePorts
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        let inset = diameter / 2 + 1
        content
            .overlay(alignment: .topLeading) {
                ForEach(ports) { port in
                    let center = port.center(in: size, inset: inset)
                    handle(port.kind)
                        .frame(width: diameter, height: diameter)
                        .position(center)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onChange(of: Declaration(ports: ports, size: size, inset: inset), initial: true) { _, declaration in
                guard declaration.size.width > 0, declaration.size.height > 0 else { return }
                declarePorts?(declaration.notePorts, size: declaration.size)
            }
    }

    @ViewBuilder
    private func handle(_ kind: FlowPortKind) -> some View {
        switch kind {
        case .input:
            Circle().fill(.white).overlay { Circle().strokeBorder(color, lineWidth: 2) }
        case .output:
            Circle().fill(color).overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
        case .both:
            Circle().fill(color.opacity(0.5)).overlay { Circle().strokeBorder(color, lineWidth: 1.5) }
        }
    }

    private struct Declaration: Equatable {
        let ports: [FlowPort]
        let size: CGSize
        let inset: CGFloat

        var notePorts: [NotePort] {
            ports.map { NotePort($0.name, position: $0.center(in: size, inset: inset), direction: $0.side, isHandle: true) }
        }
    }
}

extension View {
    /// Gives a node view flow ports: declared to the note as handles (a drag can start
    /// from them without selecting the node) and drawn inside the node's frame, inputs
    /// hollow and outputs filled.
    public func flowPorts(_ ports: [FlowPort], color: Color = .accentColor, diameter: CGFloat = 10) -> some View {
        modifier(FlowPortsModifier(ports: ports, color: color, diameter: diameter))
    }
}
