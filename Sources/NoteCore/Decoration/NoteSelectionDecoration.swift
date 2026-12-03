import SwiftUI

/// The standard selection look, for apps that keep it or build on it.
///
/// ```swift
/// .noteSelectionDecoration { context, selection in
///     NoteSelectionDecoration.drawStandard(in: &context, selection, color: .orange)
///     // ... or draw your own outlines and rectangle.
/// }
/// ```
public enum NoteSelectionDecoration {

    /// Outlines highlighted contents and connectors, draws the connection draft, the
    /// target's ports during a draft and the selection rectangle. Affordances (resize,
    /// joint and insert handles, ports to start from) are the note's affordance layer
    /// (Stage 3i UI-4), not drawn here.
    public static func drawStandard<ID>(
        in context: inout GraphicsContext,
        _ selection: NoteSelectionContext<ID>,
        color: Color = .accentColor,
        lineWidth: CGFloat = 2
    ) {
        let shading = GraphicsContext.Shading.color(color)
        for connector in selection.connectors {
            context.stroke(connector.path, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: lineWidth * 3, lineCap: .round, lineJoin: .round))
        }
        if let draft = selection.draft {
            let tint: Color = draft.target == nil ? color : (draft.isAccepted ? .green : .red)
            context.stroke(draft.path, with: .color(tint), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [6, 4]))
            if let frame = draft.targetFrame {
                context.stroke(Path(roundedRect: frame.insetBy(dx: -3, dy: -3), cornerRadius: 4), with: .color(tint), lineWidth: lineWidth)
            }
        }
        if !selection.items.isEmpty {
            var outlines = Path()
            for item in selection.items {
                // The rotated outline (Stage 3b RT-5).
                outlines.addLines(item.corners)
                outlines.closeSubpath()
            }
            context.stroke(outlines, with: shading, lineWidth: lineWidth)
        }
        if let slot = selection.dropSlot {
            context.stroke(Path(slot.insetBy(dx: 1, dy: 1)), with: shading, lineWidth: lineWidth)
        }
        if !selection.ports.isEmpty {
            var dots = Path()
            for point in selection.ports {
                dots.addEllipse(in: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8))
            }
            context.fill(dots, with: .color(.white))
            context.stroke(dots, with: shading, lineWidth: lineWidth / 2)
        }
        if let rectangle = selection.rectangle {
            let path = Path(rectangle)
            context.fill(path, with: .color(color.opacity(0.12)))
            context.stroke(path, with: shading, lineWidth: lineWidth / 2)
        }
    }
}
