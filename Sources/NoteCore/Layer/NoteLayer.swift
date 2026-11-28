import CoreGraphics
import SwiftUI

/// A world-aligned drawing plane that is not made of contents (N-LAYER-1): ink,
/// feedback strokes, guides. The note's Canvas pass draws it in world space under the
/// viewport transform, below or above the contents, in the same pass as contents and
/// connectors, so it never lags a pan or a zoom.
///
/// `drawing` runs on the main actor each time the surface prepares a pass, with the
/// region the pass shows. What it reads from observable state is tracked: a change
/// there redraws the pass (it rebuilds no content). It returns a value the renderer
/// draws off the surface's state.
public struct NoteLayer {

    public enum Placement: Sendable, Hashable {
        /// Under the contents and connectors.
        case belowContents
        /// Over the contents, under the selection decoration.
        case aboveContents
    }

    public let placement: Placement
    let drawing: @MainActor (NoteLayerContext) -> NoteLayerDrawing

    public init(
        placement: Placement = .belowContents,
        drawing: @escaping @MainActor (NoteLayerContext) -> NoteLayerDrawing
    ) {
        self.placement = placement
        self.drawing = drawing
    }
}

/// What a layer is drawn for in one pass.
public struct NoteLayerContext: Sendable {
    /// The viewport of the pass.
    public let viewport: Viewport
    /// The world region the pass shows.
    public let visibleWorld: CGRect
    /// Pixels per screen point of the display.
    public let displayScale: CGFloat
    /// True while the viewport is being panned or zoomed.
    public let isViewportMoving: Bool
    /// The surface's appearance.
    public let colorScheme: ColorScheme

    public init(
        viewport: Viewport, visibleWorld: CGRect, displayScale: CGFloat, isViewportMoving: Bool,
        colorScheme: ColorScheme = .light
    ) {
        self.viewport = viewport
        self.visibleWorld = visibleWorld
        self.displayScale = displayScale
        self.isViewportMoving = isViewportMoving
        self.colorScheme = colorScheme
    }
}

/// One pass's drawing of a layer: called by the renderer with a context in world
/// space (the viewport transform is applied).
public struct NoteLayerDrawing: Sendable {
    let draw: @Sendable (inout GraphicsContext) -> Void

    public init(_ draw: @escaping @Sendable (inout GraphicsContext) -> Void) {
        self.draw = draw
    }

    public static let empty = NoteLayerDrawing { _ in }
}
