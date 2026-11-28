import CoreGraphics
import SwiftUI

/// The geometry of a connector in world coordinates, computed by the code the note draws
/// with (Stage 3e CN-1): for the same ends, joints and style it equals the drawn
/// connector, so apps can lay out labels, accessories or their own routes on it.
///
/// ```swift
/// let ports = NotePort.standard(size: target.frame.size)
/// let geometry = NoteConnectorGeometry(
///     source: (source.frame, .zero, nil),
///     target: (target.frame, .zero, ports.first { $0.name == NotePort.leading }),
///     style: style
/// )
/// ```
public struct NoteConnectorGeometry: Sendable {

    /// Where a connector attaches to a content, and the direction it leaves or enters it
    /// along, if any.
    public struct End: Sendable, Hashable {
        public var point: CGPoint
        /// Outward unit direction (the side of a port, or the side of the border).
        public var direction: CGVector?

        public init(point: CGPoint, direction: CGVector? = nil) {
            self.point = point
            self.direction = direction
        }

        /// Where the line from the frame's center toward `point` leaves the frame, as
        /// the note attaches an end without a port; the frame rotates about its center.
        public static func border(of frame: CGRect, rotation: Angle = .zero, toward point: CGPoint) -> End {
            End(ConnectorGeometry.border(of: RotatedFrame(frame, angle: CGFloat(rotation.radians)), toward: point))
        }

        /// A port of a content at `frame`: its position is in points from the frame's
        /// top-left corner, and it turns with the frame's rotation.
        public static func port(_ port: NotePort, of frame: CGRect, rotation: Angle = .zero) -> End {
            End(ConnectorGeometry.portEnd(position: port.position, direction: port.direction, frame: frame, angle: CGFloat(rotation.radians)))
        }

        init(_ end: ConnectorGeometry.End) {
            self.init(point: end.point, direction: end.direction)
        }

        var internalEnd: ConnectorGeometry.End {
            ConnectorGeometry.End(point: point, direction: direction)
        }
    }

    public let source: End
    public let target: End
    /// The route from source to target.
    public let line: Path
    /// The end marks (arrows, dots) to fill.
    public let marks: Path
    /// Where the label is drawn (and connector accessories are placed, Stage 3d T-6).
    public let labelPoint: CGPoint
    /// The joints' points, in route order.
    public let joints: [CGPoint]
    /// On-route middle of each segment, where a joint inserted at that index leaves the
    /// route unchanged (J-2).
    public let segmentMiddles: [CGPoint]

    /// The connector between two ends through `joints`.
    public init(from source: End, through joints: [NoteJoint] = [], to target: End, style: NoteConnectorStyle) {
        let shape = ConnectorGeometry.shape(from: source.internalEnd, through: joints, to: target.internalEnd, style: style)
        self.source = source
        self.target = target
        self.line = shape.line
        self.marks = shape.marks
        self.labelPoint = shape.labelPoint
        self.joints = shape.joints
        self.segmentMiddles = shape.segmentMiddles
    }

    /// The connector between two contents, attached as the note attaches it: at the
    /// given port, or without one where the line toward the other end (its port, its
    /// nearest joint or its center) leaves the content.
    public init(
        source: (frame: CGRect, rotation: Angle, port: NotePort?),
        target: (frame: CGRect, rotation: Angle, port: NotePort?),
        joints: [NoteJoint] = [],
        style: NoteConnectorStyle
    ) {
        let ends = ConnectorGeometry.ends(
            source: (source.frame, source.port?.name),
            target: (target.frame, target.port?.name),
            joints: joints,
            sourceAngle: CGFloat(source.rotation.radians),
            targetAngle: CGFloat(target.rotation.radians)
        ) { _, frame, isSource in
            guard let port = isSource ? source.port : target.port else { return nil }
            let angle = CGFloat((isSource ? source.rotation : target.rotation).radians)
            let end = ConnectorGeometry.portEnd(position: port.position, direction: port.direction, frame: frame, angle: angle)
            return (end.point, end.direction)
        }
        self.init(from: End(ends.0), through: joints, to: End(ends.1), style: style)
    }
}
