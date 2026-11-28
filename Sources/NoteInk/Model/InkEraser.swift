import Foundation

/// An eraser (Ink SPEC 4.1); the kinds follow PencilKit's eraser types.
public struct InkEraser: Sendable, Hashable {

    public enum Kind: Sendable, Hashable {
        /// Removes every stroke it touches, whole.
        case vector
        /// Removes only the parts it touches; tilting the Pencil widens it (I-E-7).
        case bitmap
        /// Removes only the parts it touches, always at its width.
        case fixedWidthBitmap
    }

    public var kind: Kind
    /// Diameter in screen points, at any zoom (I-E-1); at least 1.
    public var width: Double

    public init(_ kind: Kind, width: Double) {
        self.kind = kind
        self.width = width.isFinite ? max(width, 1) : 1
    }

    /// The stroke eraser.
    public static func vector(width: Double = 24) -> InkEraser { InkEraser(.vector, width: width) }
    /// The pixel eraser whose size follows the Pencil's tilt.
    public static func bitmap(width: Double = 16) -> InkEraser { InkEraser(.bitmap, width: width) }
    /// The pixel eraser of a fixed size (PencilKit's tool picker uses this kind).
    public static func fixedWidthBitmap(width: Double = 16) -> InkEraser { InkEraser(.fixedWidthBitmap, width: width) }

    /// True for the kinds that erase parts of strokes.
    public var erasesParts: Bool { kind != .vector }

    /// The factor `bitmap` grows by at a Pencil altitude (I-E-7): 1 at 45° and steeper,
    /// 3 when flat; 1 without an altitude and for the other kinds.
    public func sizeFactor(altitude: Double?) -> Double {
        guard kind == .bitmap, let altitude, altitude.isFinite else { return 1 }
        let flatness = min(max(1 - altitude / (Double.pi / 4), 0), 1)
        return 1 + 2 * flatness
    }
}
