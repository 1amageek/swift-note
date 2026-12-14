import SwiftUI

/// The lifted contents of one move, drawn once (Stage 3s DL-3, DL-4): a Canvas the size of the
/// contents at the zoom, drawing their symbol with the note's renderer, as the Canvas draws a
/// move. The view that places it moves it by its offset; it is drawn again only when what it
/// draws changes (the move, the zoom, the fraction of a pixel it starts at, the app's data).
struct DragLiftCanvas<ID: Hashable & Sendable>: View, Equatable {
    let key: DragLiftKey<ID>
    /// The lifted contents' bounds at the press, in world space.
    let bounds: CGRect
    /// Their frames at the press, for the placeholder drawn while the symbol is not ready.
    let frames: [RotatedFrame]
    let zoom: CGFloat
    /// Where in its first device pixel the canvas draws the bounds' corner, in points.
    let fraction: CGPoint
    let revision: Int
    let placeholderColor: Color
    let placeholderCornerRadius: CGFloat
    let symbol: () -> AnyView

    nonisolated static func == (lhs: DragLiftCanvas, rhs: DragLiftCanvas) -> Bool {
        lhs.key == rhs.key && lhs.bounds == rhs.bounds && lhs.zoom == rhs.zoom && lhs.fraction == rhs.fraction
            && lhs.revision == rhs.revision
    }

    var body: some View {
        // The bounds' corner at `fraction`: the world maps into the canvas as into the note,
        // moved by whole pixels.
        let viewport = Viewport(
            offset: CGPoint(x: fraction.x - bounds.minX * zoom, y: fraction.y - bounds.minY * zoom), zoom: zoom
        )
        let snapshot = RenderSnapshot(
            viewport: viewport,
            connectorStrokes: [],
            connectorFills: [],
            connectorLabels: [],
            chunks: [],
            interaction: RenderSnapshot.Layer(tag: NoteRenderer.interactionTag, origin: bounds.origin, frames: 0..<frames.count),
            layerFrames: frames,
            placeholders: [],
            placeholderColor: placeholderColor,
            placeholderCornerRadius: placeholderCornerRadius,
            decoration: nil
        )
        let render = NoteRenderer.makeRenderer(snapshot: snapshot, time: 0)
        #if DEBUG
        let _ = DragLayerTesting.canvasBodies.add(1, ordering: .relaxed)
        #endif
        Canvas(
            opaque: false,
            colorMode: .nonLinear,
            rendersAsynchronously: false
        ) { context, size in
            #if DEBUG
            _ = DragLayerTesting.canvasRenders.add(1, ordering: .relaxed)
            #endif
            render(&context, size)
        } symbols: {
            symbol().tag(NoteRenderer.interactionTag)
        }
        .frame(
            width: Self.size(bounds: bounds, zoom: zoom, fraction: fraction).width,
            height: Self.size(bounds: bounds, zoom: zoom, fraction: fraction).height
        )
    }

    /// The canvas's size: the bounds at the zoom from `fraction`, to the next whole point, and
    /// one more for antialiasing.
    nonisolated static func size(bounds: CGRect, zoom: CGFloat, fraction: CGPoint) -> CGSize {
        CGSize(
            width: (bounds.width * zoom + fraction.x).rounded(.up) + 1,
            height: (bounds.height * zoom + fraction.y).rounded(.up) + 1
        )
    }
}
