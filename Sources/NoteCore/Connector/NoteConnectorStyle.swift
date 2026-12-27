import SwiftUI

/// The resolved appearance used for connector geometry, hit testing and drawing.
/// Declare appearance on `NoteConnectors` when building a note.
public struct NoteConnectorStyle: Sendable, Hashable {

    /// The coordinate system for a line or label.
    public enum Scale: Sendable, Hashable {
        /// Sizes follow the zoom of the note.
        case world
        /// Sizes stay in screen points.
        case screen
    }

    public enum Route: Sendable, Hashable {
        /// A straight line between the ends.
        case straight
        /// A cubic curve leaving and entering each end along its port's direction.
        case curved
        /// Horizontal and vertical segments.
        case orthogonal
    }

    /// Where the label sits on a route of several segments (through joints, or an
    /// orthogonal route with its stubs).
    public enum LabelPlacement: Sendable, Hashable {
        /// The middle of the middle segment.
        case middleSegment
        /// The middle of the longest segment.
        case longestSegment
    }

    /// How far a curved route's controls reach from a segment's ends along their
    /// directions: `max(minimum, length × factor)` of the segment.
    public struct Curvature: Sendable, Hashable {
        public var minimum: CGFloat
        public var factor: CGFloat

        public init(minimum: CGFloat, factor: CGFloat) {
            self.minimum = minimum.isFinite ? max(0, minimum) : 0
            self.factor = factor.isFinite ? max(0, factor) : 0
        }

        /// `max(24, length × 0.35)`.
        public static let standard = Curvature(minimum: 24, factor: 0.35)

        func controlDistance(_ length: CGFloat) -> CGFloat {
            max(minimum, length * factor)
        }
    }

    public enum EndMark: Sendable, Hashable {
        case none
        case arrow
        case dot
        /// Two strokes meeting at the end, drawn with the line's width and dash:
        /// `openArrowLength` long (points on screen for a screen-sized line, else world
        /// units), at most the last segment's length, each stroke reaching 0.55 of that
        /// to the side.
        case openArrow
    }

    /// The length of an `openArrow` end mark.
    public static let openArrowLength: CGFloat = 9

    public var route: Route
    /// Radius of the arcs that round the corners of straight routes through joints and
    /// of orthogonal routes, in world units; 0 keeps sharp corners. Each corner's arc is
    /// limited to half of its shorter segment. Curved routes have no corners.
    public var cornerRadius: CGFloat
    public var color: Color
    /// Line width, in world units (scaling with the zoom like contents) or in points on
    /// screen when `lineScalesWithZoom` is false.
    public var lineWidth: CGFloat
    /// Dash lengths, in the same units as `lineWidth`; empty for a solid line.
    public var dash: [CGFloat]
    /// How fast the dash pattern moves along the route from source to target, in the
    /// same units as `lineWidth` per second (Stage 3e CN-5); negative moves it toward the
    /// source, 0 keeps it still. A solid line does not move.
    public var dashSpeed: CGFloat
    public var sourceMark: EndMark
    public var targetMark: EndMark
    /// Text drawn at the middle of the connector, in a box of at most 240 × 60 world
    /// units (it wraps and is clipped beyond).
    public var label: String?
    public var labelFont: Font
    /// The label's text color; nil uses the line color.
    public var labelColor: Color?
    /// The rounded box behind the label; nil draws none.
    public var labelBackground: Color?
    /// Where the label sits on a route of several segments.
    public var labelPlacement: LabelPlacement
    /// True draws the label in world units, scaling with the zoom like the line; false
    /// keeps its text at the same size on screen at every zoom.
    public var labelScalesWithZoom: Bool
    /// How far curved routes bend.
    public var curvature: Curvature
    /// True keeps `lineWidth`, `dash` and `dashSpeed` in world units, scaling with the
    /// zoom like contents; false keeps them in points on screen at every zoom. End marks
    /// scale with the zoom either way.
    public var lineScalesWithZoom: Bool

    /// Clamps the corner radius for both style construction and declarations.
    static func normalizedRadius(_ radius: CGFloat) -> CGFloat {
        radius.isFinite ? max(0, radius) : 0
    }

    /// Keeps a nonfinite speed from entering dash phase arithmetic.
    static func normalizedSpeed(_ speed: CGFloat) -> CGFloat {
        speed.isFinite ? speed : 0
    }

    public init(
        route: Route = .curved,
        cornerRadius: CGFloat = 0,
        color: Color = Color(white: 0.45),
        lineWidth: CGFloat = 1.5,
        dash: [CGFloat] = [],
        dashSpeed: CGFloat = 0,
        sourceMark: EndMark = .none,
        targetMark: EndMark = .arrow,
        label: String? = nil,
        labelFont: Font = .caption,
        labelColor: Color? = nil,
        labelBackground: Color? = .white,
        labelPlacement: LabelPlacement = .middleSegment,
        labelScalesWithZoom: Bool = true,
        curvature: Curvature = .standard,
        lineScalesWithZoom: Bool = true
    ) {
        self.route = route
        self.cornerRadius = Self.normalizedRadius(cornerRadius)
        self.color = color
        self.lineWidth = lineWidth
        self.dash = dash
        self.dashSpeed = Self.normalizedSpeed(dashSpeed)
        self.sourceMark = sourceMark
        self.targetMark = targetMark
        self.label = label
        self.labelFont = labelFont
        self.labelColor = labelColor
        self.labelBackground = labelBackground
        self.labelPlacement = labelPlacement
        self.labelScalesWithZoom = labelScalesWithZoom
        self.curvature = curvature
        self.lineScalesWithZoom = lineScalesWithZoom
    }
}
