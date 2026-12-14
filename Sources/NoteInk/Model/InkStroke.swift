import CoreGraphics
import Foundation

/// The kind of ink a stroke is drawn with.
public enum InkKind: String, Codable, Sendable, Hashable {
    /// Opaque; width follows the force.
    case pen
    /// Translucent, constant width; does not darken where it crosses itself.
    case marker
}

/// One stroke the app owns and persists (I-D-1). Its world bounds are derived from the
/// samples by Ink and not stored.
public struct InkStroke: Sendable, Hashable, Identifiable {
    public let id: UUID
    public var kind: InkKind
    public var color: InkColor
    /// Width in world units (the tool's screen width over the zoom at the stroke's
    /// start, I-D-4).
    public var width: Double
    public var samples: [InkSample]

    public init(id: UUID = UUID(), kind: InkKind, color: InkColor, width: Double, samples: [InkSample]) {
        self.id = id
        self.kind = kind
        self.color = color
        self.width = width.isFinite ? max(width, 0) : 0
        self.samples = samples
    }
}

/// Decoding failures of the stroke format (I-D-3).
public enum InkFormatError: Error, Equatable, Sendable {
    /// The data was written by a newer format than this version reads.
    case unsupportedVersion(Int)
}

extension InkStroke: Codable {
    /// The format version written; decoding reads this and every older version.
    public static let formatVersion = 1

    private enum CodingKeys: String, CodingKey {
        case version = "v", id, kind, color, width, samples
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version <= Self.formatVersion else { throw InkFormatError.unsupportedVersion(version) }
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            kind: try container.decode(InkKind.self, forKey: .kind),
            color: try container.decode(InkColor.self, forKey: .color),
            width: try container.decode(Double.self, forKey: .width),
            samples: try container.decode([InkSample].self, forKey: .samples)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.formatVersion, forKey: .version)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(color, forKey: .color)
        try container.encode(width, forKey: .width)
        try container.encode(samples, forKey: .samples)
    }
}

/// One user operation on ink, for the app to apply and register undo for (I-D-5).
public enum InkEdit: Sendable, Equatable {
    /// A stroke was drawn.
    case add(InkStroke)
    /// One stroke-eraser drag removed these strokes (in the app's order), with their
    /// full values so undo can restore them.
    case erase([InkStroke])
    /// One pixel-eraser drag erased parts of these strokes (in the app's order): replace
    /// each original in place by its pieces (none when it was erased whole, I-E-5).
    case split([InkSplit])
}

/// A stroke a pixel eraser touched and the pieces left of it (I-E-5).
public struct InkSplit: Sendable, Equatable {
    /// The stroke as stored before the drag, so undo can restore it.
    public let original: InkStroke
    /// The parts outside the eraser, in stroke order, each with a new ID; empty when the
    /// whole stroke was erased.
    public let pieces: [InkStroke]

    public init(original: InkStroke, pieces: [InkStroke]) {
        self.original = original
        self.pieces = pieces
    }
}

/// What Apple Pencil (or a finger, when allowed) does on the note.
public enum InkInput: Sendable, Hashable {
    /// Draws with this tool.
    case draw(InkTool)
    /// Erases what the drag touches, by the eraser's kind (section 4.1).
    case erase(InkEraser)
    /// Pencil input is not taken (contents get it).
    case none
}

/// The tool strokes are drawn with. Width is in screen points: a stroke looks as wide
/// as the tool while it is drawn, at any zoom (I-D-4).
public struct InkTool: Sendable, Hashable {
    public var kind: InkKind
    public var color: InkColor
    public var width: Double

    public init(kind: InkKind, color: InkColor, width: Double) {
        self.kind = kind
        self.color = color
        self.width = width.isFinite ? max(width, 0.1) : 1
    }

    public static func pen(_ color: InkColor = .black, width: Double = 3) -> InkTool {
        InkTool(kind: .pen, color: color, width: width)
    }

    public static func marker(_ color: InkColor = InkColor(red: 1, green: 0.85, blue: 0, alpha: 0.4), width: Double = 16) -> InkTool {
        InkTool(kind: .marker, color: color, width: width)
    }

    /// The diameter, in screen points, of what the tool lays down at a sample of `force`
    /// (0…1; nil for input without force, a mouse or a finger): a pen's follows the force,
    /// a marker's is its width (I-R-8). An app shows it to mark where the tool will draw.
    public func nibDiameter(force: Double? = nil) -> Double {
        let sample = InkSample(location: .zero, force: force)
        return Double(InkOutline.halfWidth(sample, kind: kind, width: width)) * 2
    }
}
