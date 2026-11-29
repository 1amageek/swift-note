import CoreGraphics
import SwiftUI

enum NoteRenderer {

    /// Tag of the symbol holding the contents of the active drag or resize. Chunk tags
    /// are non-negative, so this never collides with one.
    static let interactionTag = -1

    /// Builds the Canvas renderer for one pass from a value snapshot.
    /// - Parameter time: seconds on the display's timeline, for moving dashes (CN-5).
    nonisolated static func makeRenderer(
        snapshot: RenderSnapshot,
        time: Double = 0
    ) -> (inout GraphicsContext, CGSize) -> Void {
        { context, _ in
            draw(snapshot, time: time, in: &context)
        }
    }

    /// Draws contents in world space under the viewport transform (placeholders of
    /// contents that are not admitted, chunk symbols in back-to-front order, the
    /// interaction layer), then the selection decoration in screen space.
    ///
    /// `GraphicsContext.resolveSymbol(id:)` scans the whole symbol list on every call
    /// (measured, package SPEC 12.3), so it is called once per visible layer, never once
    /// per content.
    nonisolated static func draw(
        _ snapshot: RenderSnapshot,
        time: Double = 0,
        in context: inout GraphicsContext
    ) {
        let viewport = snapshot.viewport
        var world = context
        world.translateBy(x: viewport.offset.x, y: viewport.offset.y)
        world.scaleBy(x: viewport.zoom, y: viewport.zoom)

        for layer in snapshot.layersBelow {
            var layerContext = world
            layer.draw(&layerContext)
        }
        drawConnectors(snapshot, time: time, in: &world)

        let radius = snapshot.placeholderCornerRadius / viewport.zoom
        let placeholder = GraphicsContext.Shading.color(snapshot.placeholderColor)
        fillPlaceholders(snapshot.placeholders[...], radius: radius, shading: placeholder, in: &world)

        for chunk in snapshot.chunks {
            draw(chunk, frames: snapshot.layerFrames, radius: radius, placeholder: placeholder, in: &world)
        }
        if let interaction = snapshot.interaction {
            draw(interaction, frames: snapshot.layerFrames, radius: radius, placeholder: placeholder, in: &world)
        }
        for layer in snapshot.layersAbove {
            var layerContext = world
            layer.draw(&layerContext)
        }
        // Decorations are drawn in screen space so line widths and handle sizes do not
        // scale with the zoom.
        snapshot.decoration?(&context)
    }

    private nonisolated static func drawConnectors(_ snapshot: RenderSnapshot, time: Double, in context: inout GraphicsContext) {
        let screen = 1 / max(snapshot.viewport.zoom, 0.0001)
        for stroke in snapshot.connectorStrokes {
            // A screen-sized stroke's width, dash and phase are points: in world units they
            // are divided by the zoom.
            let scale = stroke.scalesWithZoom ? 1 : screen
            var path = stroke.path
            for arrow in stroke.openArrows {
                path.addPath(ConnectorGeometry.openArrowPath(arrow, length: NoteConnectorStyle.openArrowLength * scale))
            }
            context.stroke(
                path, with: .color(stroke.color),
                style: StrokeStyle(
                    lineWidth: stroke.lineWidth * scale, lineCap: .round, lineJoin: .round,
                    dash: stroke.dash.map { $0 * scale }, dashPhase: stroke.dashPhase(at: time) * scale
                )
            )
        }
        for fill in snapshot.connectorFills {
            context.fill(fill.path, with: .color(fill.color))
        }
        let zoom = max(snapshot.viewport.zoom, 0.0001)
        for label in snapshot.connectorLabels {
            // A screen-sized label is drawn around its point at 1 / zoom, so its text keeps
            // its size on screen.
            var labelContext = context
            var center = label.point
            if !label.scalesWithZoom {
                labelContext.translateBy(x: label.point.x, y: label.point.y)
                labelContext.scaleBy(x: 1 / zoom, y: 1 / zoom)
                center = .zero
            }
            let text = labelContext.resolve(Text(label.text).font(label.font).foregroundStyle(label.color))
            let limit = RenderSnapshot.ConnectorLabel.maximumSize
            let size = text.measure(in: limit)
            let textRect = CGRect(
                x: center.x - size.width / 2, y: center.y - size.height / 2,
                width: size.width, height: size.height
            )
            if let background = label.background {
                let box = textRect.insetBy(dx: -5, dy: -2)
                labelContext.fill(Path(roundedRect: box, cornerRadius: min(box.height / 2, 10)), with: .color(background))
            }
            // Drawn in the rect it was measured in, so a wrapped label wraps the same way.
            labelContext.draw(text, in: textRect)
        }
    }

    private nonisolated static func draw(
        _ layer: RenderSnapshot.Layer,
        frames: [RotatedFrame],
        radius: CGFloat,
        placeholder: GraphicsContext.Shading,
        in context: inout GraphicsContext
    ) {
        if let symbol = context.resolveSymbol(id: layer.tag) {
            context.draw(symbol, at: layer.origin, anchor: .topLeading)
        } else {
            // Created in this pass and not evaluated by SwiftUI yet: keep its contents
            // visible as placeholders instead of leaving a gap.
            fillPlaceholders(frames[layer.frames], radius: radius, shading: placeholder, in: &context)
        }
    }

    private nonisolated static func fillPlaceholders(
        _ frames: ArraySlice<RotatedFrame>,
        radius: CGFloat,
        shading: GraphicsContext.Shading,
        in context: inout GraphicsContext
    ) {
        guard !frames.isEmpty else { return }
        var path = Path()
        for placement in frames {
            let rect = placement.frame
            guard placement.isRotated else {
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius))
                continue
            }
            // Rotated about the frame's center (Stage 3b RT-2).
            let turn = CGAffineTransform(translationX: rect.midX, y: rect.midY)
                .rotated(by: placement.angle)
                .translatedBy(x: -rect.midX, y: -rect.midY)
            path.addPath(Path(roundedRect: rect, cornerSize: CGSize(width: radius, height: radius)).applying(turn))
        }
        context.fill(path, with: shading)
    }
}
