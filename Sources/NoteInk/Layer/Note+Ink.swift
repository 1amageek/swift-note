import NoteCore
import SwiftUI

extension Note {
    /// Draws the app's ink strokes on the note and lets Apple Pencil draw and erase them
    /// (Ink SPEC). `onEdit` receives one `InkEdit` per stroke or eraser drag; apply it to
    /// `strokes` (and register undo) to keep the ink. Strokes are identified by `id`.
    ///
    /// ```swift
    /// Note {
    ///     NoteContents(items, frame: \.frame) { item in ItemView(item) }
    /// }
    /// .noteInk(ink, strokes: model.strokes) { edit in model.apply(edit) }
    /// ```
    public func noteInk<Strokes: RandomAccessCollection>(
        _ ink: InkLayer,
        strokes: Strokes,
        onEdit: @escaping (InkEdit) -> Void
    ) -> Note where Strokes.Element == InkStroke, Strokes: Sendable {
        ink.editHandler = onEdit
        // One snapshot per evaluation of the app's body: passes in between (every frame of
        // a pan) see the same snapshot and skip comparing the strokes.
        let snapshot = InkStrokesSnapshot(strokes)
        return noteLayer(NoteLayer(placement: ink.placement) { context in
            ink.drawing(strokes: snapshot, context: context)
        })
        .noteInputExtension(ink)
    }
}
