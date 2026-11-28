import CoreGraphics
import NoteCore

/// A port of a flow node: a named handle on one side of the node.
public struct FlowPort: Sendable, Hashable, Identifiable {
    public var name: String
    public var kind: FlowPortKind
    public var side: NotePort.Direction
    /// Position along the side, from 0 (top or leading end) to 1.
    public var offset: CGFloat

    public var id: String { name }

    public init(_ name: String, kind: FlowPortKind, side: NotePort.Direction, offset: CGFloat = 0.5) {
        self.name = name
        self.kind = kind
        self.side = side
        self.offset = min(max(offset, 0), 1)
    }

    public static func input(_ name: String = "in", side: NotePort.Direction = .leading, offset: CGFloat = 0.5) -> FlowPort {
        FlowPort(name, kind: .input, side: side, offset: offset)
    }

    public static func output(_ name: String = "out", side: NotePort.Direction = .trailing, offset: CGFloat = 0.5) -> FlowPort {
        FlowPort(name, kind: .output, side: side, offset: offset)
    }

    /// The handle's center in a node of `size`: on the side, inset by `inset` so the
    /// whole handle lies inside the node's frame.
    func center(in size: CGSize, inset: CGFloat) -> CGPoint {
        switch side {
        case .top: CGPoint(x: size.width * offset, y: inset)
        case .bottom: CGPoint(x: size.width * offset, y: size.height - inset)
        case .leading: CGPoint(x: inset, y: size.height * offset)
        case .trailing: CGPoint(x: size.width - inset, y: size.height * offset)
        }
    }
}
