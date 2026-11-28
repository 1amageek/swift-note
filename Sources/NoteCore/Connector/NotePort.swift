import CoreGraphics

/// A named connection point of a content.
///
/// Every content has the ports `top`, `bottom`, `leading`, `trailing` and `center`.
/// A content view declares more with `@Environment(\.noteContentPorts)`, for example
/// one per table row.
public struct NotePort: Sendable, Hashable {

    /// The side a port faces; connectors leave and enter along it.
    public enum Direction: Sendable, Hashable {
        case top, bottom, leading, trailing

        /// The outward unit vector of the side, in the content's unrotated axes.
        public var vector: CGVector {
            switch self {
            case .top: CGVector(dx: 0, dy: -1)
            case .bottom: CGVector(dx: 0, dy: 1)
            case .leading: CGVector(dx: -1, dy: 0)
            case .trailing: CGVector(dx: 1, dy: 0)
            }
        }
    }

    public static let top = "top"
    public static let bottom = "bottom"
    public static let leading = "leading"
    public static let trailing = "trailing"
    public static let center = "center"

    public var name: String
    /// Position in the content's coordinates (points from its top-left corner).
    public var position: CGPoint
    public var direction: Direction?
    /// The content draws this port as a visible handle: a connection can start from it
    /// whether or not the content is selected (K-1). Other ports start connections only
    /// from the selected content.
    public var isHandle: Bool

    public init(_ name: String, position: CGPoint, direction: Direction?, isHandle: Bool = false) {
        self.name = name
        self.position = position
        self.direction = direction
        self.isHandle = isHandle
    }

    /// The ports every content has, for a content of `size`: the middles of its four
    /// sides facing out, and its center without a direction.
    public static func standard(size: CGSize) -> [NotePort] {
        [
            NotePort(top, position: CGPoint(x: size.width / 2, y: 0), direction: .top),
            NotePort(bottom, position: CGPoint(x: size.width / 2, y: size.height), direction: .bottom),
            NotePort(leading, position: CGPoint(x: 0, y: size.height / 2), direction: .leading),
            NotePort(trailing, position: CGPoint(x: size.width, y: size.height / 2), direction: .trailing),
            NotePort(center, position: CGPoint(x: size.width / 2, y: size.height / 2), direction: nil),
        ]
    }
}
