import SwiftUI

extension View {
    /// Draws, above this view, the contents being dragged in the notes inside it (Stage 3s).
    ///
    /// Apply it to the view that holds a note and the app's views a drag must go over (a bar,
    /// a dock): a content the person drags is then drawn above all of them, inside the note's
    /// frame, as it looks in the note. The layer takes no input, so the app's views still take
    /// the drag's hover and drops. Contents drawn by their live view at the time (a playing or
    /// edited content), contents declared behind the connectors, and connectors stay in the
    /// note. The innermost layer takes the notes inside it.
    public func noteDragLayer() -> some View {
        modifier(NoteDragLayer(style: PlainNoteDragLiftStyle()))
    }

    /// The same, showing the dragged contents through `style` (Stage 3s DL-7): the app
    /// decides how they look while they move, for example smaller over one of its views.
    public func noteDragLayer<Style: NoteDragLiftStyle>(_ style: Style) -> some View {
        modifier(NoteDragLayer(style: style))
    }
}

/// The drag layer (Stage 3s): one lift view per note inside, above the content.
struct NoteDragLayer<Style: NoteDragLiftStyle>: ViewModifier {
    let style: Style

    func body(content: Content) -> some View {
        let style = AnyNoteDragLiftStyle(style)
        return content
            .overlayPreferenceValue(DragLiftPreference.self) { sources in
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        ForEach(sources, id: \.owner) { source in
                            let frame = proxy[source.anchor]
                            source.makeView(frame.size, style)
                                .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                                .clipped()
                                .offset(x: frame.minX, y: frame.minY)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                // DL-5: presses, hover and drops go where they went.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            // DL-6: an outer layer does not draw these notes again.
            .transformPreference(DragLiftPreference.self) { $0 = [] }
    }
}
