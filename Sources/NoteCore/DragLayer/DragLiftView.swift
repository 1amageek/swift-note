import SwiftUI

/// A note's moves in the drag layer (Stage 3s): the lifted contents of the current move, at its
/// position, and the report to the note that they are drawn here (DL-2).
///
/// It reads the interaction while idle and nothing else, so a pan does not update it (DL-4).
/// A move frame re-runs only this body, which changes one offset: the canvas inside compares
/// equal and is not drawn again.
struct DragLiftView<ID: Hashable & Sendable>: View {
    let surface: NoteSurface<ID>
    /// The note's size.
    let size: CGSize
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let state = surface.state
        if case .drag = state.machine.mode, let plan = surface.dragLiftPlan(size: size, displayScale: displayScale) {
            let viewport = state.viewport
            let scale = max(displayScale, 1)
            // The canvas starts at a device pixel and draws the contents at the fraction of a
            // pixel they are at; it moves by whole pixels (DL-3).
            let start = viewport.worldToScreen(plan.bounds.origin)
            let fraction = CGPoint(x: Self.fraction(start.x, scale: scale), y: Self.fraction(start.y, scale: scale))
            let now = viewport.worldToScreen(CGPoint(
                x: plan.bounds.minX + plan.translation.width, y: plan.bounds.minY + plan.translation.height
            ))
            let key = plan.key
            DragLiftCanvas(
                key: key,
                bounds: plan.bounds,
                frames: plan.entries.map { entry in
                    RotatedFrame(entry.frame, angle: surface.index.positionByID[entry.id].map(surface.index.rotation) ?? 0)
                },
                zoom: viewport.zoom,
                fraction: fraction,
                revision: surface.indexRevision,
                placeholderColor: surface.configuration.placeholderColor,
                placeholderCornerRadius: surface.configuration.placeholderCornerRadius,
                symbol: { surface.dragLiftSymbol(plan) }
            )
            .equatable()
            .offset(
                x: Self.pixel(now.x - fraction.x, scale: scale),
                y: Self.pixel(now.y - fraction.y, scale: scale)
            )
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .onChange(of: key, initial: true) { _, key in state.showLift(key) }
            .onDisappear { state.hideLift(key) }
        }
    }

    /// The part of `value` past the device pixel below it, in points.
    static func fraction(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        value - (value * scale).rounded(.down) / scale
    }

    /// `value` on the nearest device pixel, in points.
    static func pixel(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }
}
