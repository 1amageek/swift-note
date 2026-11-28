import CoreGraphics

/// A point a connector's route passes through, in world space.
///
/// Curved routes use the control offsets when given (relative to `point`); without them
/// the curve passes through smoothly, tangent to its neighbors.
public struct NoteJoint: Sendable, Hashable, Codable {
    public var point: CGPoint
    /// Control before the joint, as an offset from `point`.
    public var incoming: CGVector?
    /// Control after the joint, as an offset from `point`.
    public var outgoing: CGVector?

    public init(_ point: CGPoint, incoming: CGVector? = nil, outgoing: CGVector? = nil) {
        self.point = point
        self.incoming = incoming
        self.outgoing = outgoing
    }

    /// The joint moved by a translation, controls unchanged.
    func translated(by translation: CGSize) -> NoteJoint {
        NoteJoint(CGPoint(x: point.x + translation.width, y: point.y + translation.height), incoming: incoming, outgoing: outgoing)
    }

    /// The joint read in the other direction: incoming and outgoing swap.
    var reversed: NoteJoint {
        NoteJoint(point, incoming: outgoing, outgoing: incoming)
    }
}
