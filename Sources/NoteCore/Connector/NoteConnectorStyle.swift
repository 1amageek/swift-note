import SwiftUI

/// How one connector looks. The app decides it per connector.
public struct NoteConnectorStyle: Sendable, Hashable {

    public enum Route: Sendable, Hashable {
        /// A straight line between the ends.
        case straight
        /// A cubic curve leaving and entering each end along its port's direction.
        case curved
        /// Horizontal and vertical segments.
        case orthogonal
    }

    public enum EndMark: Sendable, Hashable {
        case none
        case arrow
        case dot
    }

    public var route: Route
    /// Radius of the arcs that round the corners of straight routes through joints and
    /// of orthogonal routes, in world units; 0 keeps sharp corners. Each corner's arc is
    /// limited to half of its shorter segment. Curved routes have no corners.
    public var cornerRadius: CGFloat
    public var color: Color
    /// Line width in world units; connectors scale with the zoom like contents.
    public var lineWidth: CGFloat
    /// Dash lengths in world units; empty for a solid line.
    public var dash: [CGFloat]
    /// How fast the dash pattern moves along the route from source to target, in world
    /// units per second (Stage 3e CN-5); negative moves it toward the source, 0 keeps it
    /// still. A solid line does not move.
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
        labelBackground: Color? = .white
    ) {
        self.route = route
        self.cornerRadius = cornerRadius.isFinite ? max(0, cornerRadius) : 0
        self.color = color
        self.lineWidth = lineWidth
        self.dash = dash
        self.dashSpeed = dashSpeed.isFinite ? dashSpeed : 0
        self.sourceMark = sourceMark
        self.targetMark = targetMark
        self.label = label
        self.labelFont = labelFont
        self.labelColor = labelColor
        self.labelBackground = labelBackground
    }
}
