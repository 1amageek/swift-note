import CoreGraphics
import SwiftUI

/// What the selection looks like on screen in one pass, for the app to draw or to place
/// controls with. All geometry is in the note's screen coordinates.
public struct NoteSelectionContext<ID: Hashable & Sendable>: Sendable {

    public enum Phase: Sendable, Hashable {
        case idle
        case dragging
        case resizing
        case selectingRectangle
        case connecting
        case movingJoint
    }

    /// A highlighted connector's path in screen space.
    public struct Connector: Sendable {
        public let id: ID
        public let path: Path
    }

    /// The connection being dragged.
    public struct Draft: Sendable {
        /// From the source port to the target, or to the pointer without a target.
        public let path: Path
        /// The content under the pointer and its frame, if any.
        public let target: ID?
        public let targetFrame: CGRect?
        /// Whether releasing here connects (the rule accepts the target).
        public let isAccepted: Bool
    }

    public struct Item: Sendable, Hashable {
        public let id: ID
        /// The content's unrotated frame on screen.
        public let frame: CGRect
        /// The content's rotation about the frame's center (Stage 3b RT-5).
        public let rotation: Angle
        /// The rotated frame's corners on screen: top-leading, top-trailing,
        /// bottom-trailing, bottom-leading. Equal to the frame's corners when unrotated.
        public let corners: [CGPoint]
    }

    public let phase: Phase
    /// Highlighted contents that are visible: the selection, or during a rectangle
    /// selection what it will select. Frames follow drags and resizes.
    public let items: [Item]
    /// The corners of the only selected resizable content that is not edited, while idle,
    /// and of the content being resized; for drawing only. Resize affordances are the
    /// note's affordance layer (Stage 3i).
    public let handles: [CGPoint]
    /// `NoteConfiguration.handleSize`, in points.
    public let handleSize: CGFloat
    /// The rectangle of a rectangle selection in progress.
    public let rectangle: CGRect?
    public let zoom: CGFloat
    /// Highlighted connectors that are visible.
    public let connectors: [Connector]
    /// The ports of the content under the pointer during a connection draft; for drawing
    /// only. The ports to start a connection from are affordances (Stage 3i).
    public let ports: [CGPoint]
    public let draft: Draft?
    /// Joint handles of the only selected connector (or of the one whose joint moves).
    public let joints: [CGPoint]
    /// Insert handles at the middle of that connector's segments.
    public let jointInserts: [CGPoint]
    /// The slot a drag would end in (Stage 3k S-5).
    public let dropSlot: CGRect?

    /// Union of the highlighted contents as drawn (rotated), if any.
    public var bounds: CGRect? {
        let points = items.flatMap(\.corners)
        guard let first = points.first else { return nil }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    public init(
        phase: Phase, items: [Item], handles: [CGPoint], handleSize: CGFloat, rectangle: CGRect?, zoom: CGFloat,
        connectors: [Connector] = [], ports: [CGPoint] = [], draft: Draft? = nil,
        joints: [CGPoint] = [], jointInserts: [CGPoint] = [], dropSlot: CGRect? = nil
    ) {
        self.dropSlot = dropSlot
        self.joints = joints
        self.jointInserts = jointInserts
        self.phase = phase
        self.items = items
        self.handles = handles
        self.handleSize = handleSize
        self.rectangle = rectangle
        self.zoom = zoom
        self.connectors = connectors
        self.ports = ports
        self.draft = draft
    }
}

extension NoteSelectionContext.Item {
    init(_ id: ID, _ frame: CGRect, rotation: CGFloat = 0) {
        self.id = id
        self.frame = frame
        self.rotation = .radians(rotation)
        self.corners = RotatedFrame(frame, angle: rotation).corners
    }
}
