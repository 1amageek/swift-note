import CoreGraphics
import SwiftUI

/// Everything the renderer needs for one pass, as plain values in world space. The
/// renderer never reads main-actor state, so it can be built by a `nonisolated` factory.
struct RenderSnapshot: Sendable {

    /// A symbol to draw with its contents' frames for the placeholder fallback.
    struct Layer: Sendable {
        /// Tag of the symbol in the Canvas symbols.
        let tag: Int
        /// World-space point the symbol's top-left corner is drawn at.
        let origin: CGPoint
        /// Range in `layerFrames` of the layer's content frames as drawn, used as
        /// placeholders if the symbol cannot be resolved yet in this pass.
        let frames: Range<Int>
    }

    /// Connector lines with one stroke style, in world space.
    struct ConnectorStroke: Sendable {
        let path: Path
        let color: Color
        let lineWidth: CGFloat
        let dash: [CGFloat]
        /// World units per second the dash moves along the path (CN-5).
        var dashSpeed: CGFloat = 0
        /// False: `lineWidth`, `dash` and `dashSpeed` are in points on screen.
        var scalesWithZoom = true
        /// Open arrow end marks drawn with this stroke.
        var openArrows: [ConnectorGeometry.OpenArrow] = []

        /// Whether the stroke moves: a dash with a speed.
        var isAnimated: Bool { dashSpeed != 0 && !dash.isEmpty }

        /// The dash phase at `time` seconds: the pattern travels toward the path's end.
        func dashPhase(at time: Double) -> CGFloat {
            guard isAnimated else { return 0 }
            // One period of the pattern (twice for an odd count, as dashes repeat).
            let period = dash.reduce(0, +) * (dash.count.isMultiple(of: 2) ? 1 : 2)
            guard period > 0 else { return 0 }
            return -CGFloat((Double(dashSpeed) * time).truncatingRemainder(dividingBy: Double(period)))
        }
    }

    struct ConnectorFill: Sendable {
        let path: Path
        let color: Color
    }

    struct ConnectorLabel: Sendable {
        /// Largest box a label is laid out in, in world units (in points on screen for a
        /// label kept at its screen size).
        static let maximumSize = CGSize(width: 240, height: 60)
        /// The zoom a screen-sized label's culling margin is counted at (the default lowest
        /// zoom).
        static let lowestScreenSizedZoom: CGFloat = 0.1
        let text: String
        let point: CGPoint
        let font: Font
        let color: Color
        let background: Color?
        /// False keeps the text at its size on screen at every zoom.
        let scalesWithZoom: Bool

        init(text: String, point: CGPoint, style: NoteConnectorStyle) {
            self.text = text
            self.point = point
            font = style.labelFont
            color = style.labelColor ?? style.color
            background = style.labelBackground
            scalesWithZoom = style.labelScalesWithZoom
        }
    }

    /// Connectors drawn together.
    struct Connectors: Sendable {
        var strokes: [ConnectorStroke] = []
        var fills: [ConnectorFill] = []
        var labels: [ConnectorLabel] = []
    }

    let viewport: Viewport
    /// World layers under the connectors and contents (N-LAYER-1).
    var layersBelow: [NoteLayerDrawing] = []
    /// World layers over the contents, under the decoration.
    var layersAbove: [NoteLayerDrawing] = []
    /// Connectors drawn below the contents, above those behind them (C-2, Stage 2b Z-1):
    /// only those near the visible region.
    let connectorStrokes: [ConnectorStroke]
    let connectorFills: [ConnectorFill]
    let connectorLabels: [ConnectorLabel]
    /// Connectors drawn between `interactionBehind` and `interaction` (Z-3).
    var lifted = Connectors()
    /// Visible chunks behind the connectors, in back-to-front (data) order.
    var chunksBehind: [Layer] = []
    /// Visible chunks in back-to-front (data) order.
    let chunks: [Layer]
    /// Contents being dragged or resized that are declared behind the connectors, drawn
    /// above the chunks and below the lifted connectors.
    var interactionBehind: Layer?
    /// Contents being dragged or resized, drawn above the chunks.
    let interaction: Layer?
    /// World-space frames referenced by the chunks and the interaction layers.
    let layerFrames: [RotatedFrame]
    /// World-space frames of visible contents behind the connectors not admitted yet.
    var placeholdersBehind: [RotatedFrame] = []
    /// World-space frames of visible contents that are not admitted yet.
    let placeholders: [RotatedFrame]
    let placeholderColor: Color
    /// Placeholder corner radius in screen points.
    let placeholderCornerRadius: CGFloat
    /// Draws the app's selection decoration in screen space, above the contents.
    let decoration: (@Sendable (inout GraphicsContext) -> Void)?
}
