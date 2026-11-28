import CoreGraphics
import SwiftUI

/// Operational values of a note surface. None of them changes what is correct to
/// draw; they trade work per pass against latency. Defaults follow the benchmark
/// rule in `Sources/NoteCore/SPEC.md` and must be re-measured with
/// `NoteCoreBenchmark` when changed.
public struct NoteConfiguration: Sendable, Hashable {

    /// Allowed zoom range; requested zooms are clamped into it.
    public var zoomLimits: ClosedRange<CGFloat>

    /// Edge length, in world units, of one spatial grid cell.
    public var gridCellSize: CGFloat

    /// Margin, in screen sizes, around the visible region inside which contents enter
    /// the residency band.
    public var enterMargin: CGFloat

    /// Margin, in screen sizes, around the visible region outside which contents leave
    /// the residency band. Must be at least `enterMargin`.
    public var leaveMargin: CGFloat

    /// Number of contents whose SwiftUI views may be created in one surface pass.
    public var admissionsPerPass: Int

    /// Number of consecutive data positions drawn by one Canvas symbol. Smaller chunks
    /// re-render less when one content changes; larger chunks mean fewer symbols for
    /// `GraphicsContext.resolveSymbol(id:)` to scan.
    public var contentsPerChunk: Int

    /// Fill drawn for a visible content whose symbol is not admitted yet.
    public var placeholderColor: Color

    /// Corner radius of the placeholder, in screen points.
    public var placeholderCornerRadius: CGFloat

    /// Color of selection outlines, resize handles and the selection rectangle.
    public var selectionColor: Color

    /// Width of selection outlines, in screen points.
    public var selectionLineWidth: CGFloat

    /// Edge length of a resize handle, in screen points; also its hit area.
    public var handleSize: CGFloat

    /// The user pans with scroll or two fingers (Stage 3c V-6); commands always move the
    /// viewport.
    public var allowsPan: Bool = true

    /// The user zooms with magnify or pinch (Stage 3c V-6); commands always move the
    /// viewport.
    public var allowsZoom: Bool = true

    /// Contents and connectors can be hit (Stage 3d T-3). False suspends their hit testing
    /// (for example while the app draws with a pen): presses select, move, resize, connect
    /// and tap nothing; the viewport still pans and zooms.
    public var allowsContentInteraction: Bool = true

    /// Read-only (Stage 3b RO-1): contents can be selected and the viewport moves, but
    /// nothing is moved, resized, connected, deleted or edited and no edit is emitted.
    public var isReadOnly: Bool = false

    /// Snap to grid (Stage 3b SN-1): drags put the pressed content's frame origin, and
    /// resizes the moving corner, on multiples of this world length. Nil turns it off.
    public var snapGrid: CGFloat? = nil {
        didSet { if let grid = snapGrid, !(grid.isFinite && grid > 0) { snapGrid = nil } }
    }

    public init(
        zoomLimits: ClosedRange<CGFloat> = 0.1...4,
        gridCellSize: CGFloat = 512,
        enterMargin: CGFloat = 0.5,
        leaveMargin: CGFloat = 1.5,
        admissionsPerPass: Int = 16,
        contentsPerChunk: Int = 32,
        placeholderColor: Color = Color.secondary.opacity(0.15),
        placeholderCornerRadius: CGFloat = 6,
        selectionColor: Color = .accentColor,
        selectionLineWidth: CGFloat = 2,
        handleSize: CGFloat = 8
    ) {
        self.zoomLimits = zoomLimits
        self.gridCellSize = gridCellSize
        self.enterMargin = enterMargin
        self.leaveMargin = max(leaveMargin, enterMargin)
        self.admissionsPerPass = max(1, admissionsPerPass)
        self.contentsPerChunk = max(1, contentsPerChunk)
        self.placeholderColor = placeholderColor
        self.placeholderCornerRadius = placeholderCornerRadius
        self.selectionColor = selectionColor
        self.selectionLineWidth = selectionLineWidth
        self.handleSize = max(1, handleSize)
    }
}
