import SwiftUI

/// What a note gives the drag layer above it (Stage 3s): where the note is and how to draw its
/// moves. Published by `Note` outside its hosted surface, so it reaches the app's views.
///
/// Two sources are equal for the same note, app data and place, so a move frame (which
/// changes none of them) does not update the layer's list: only the lift view reads the move.
struct DragLiftSource: Equatable {
    let owner: ObjectIdentifier
    let revision: Int
    let anchor: Anchor<CGRect>
    /// The lift view of the note, at the note's size, showing the contents through the style.
    let makeView: @MainActor (CGSize, AnyNoteDragLiftStyle) -> AnyView

    static func == (lhs: DragLiftSource, rhs: DragLiftSource) -> Bool {
        lhs.owner == rhs.owner && lhs.revision == rhs.revision && lhs.anchor == rhs.anchor
    }
}

/// The notes inside a view that a drag layer can draw the moves of (Stage 3s).
struct DragLiftPreference: PreferenceKey {
    static let defaultValue: [DragLiftSource] = []

    static func reduce(value: inout [DragLiftSource], nextValue: () -> [DragLiftSource]) {
        value.append(contentsOf: nextValue())
    }
}
