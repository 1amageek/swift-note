import CoreGraphics
import SwiftUI

extension EnvironmentValues {
    /// True for the one content that is being edited. Its view is mounted live on top
    /// of the note while this is true, so it can receive input.
    @Entry public var isNoteEditing: Bool = false

    /// True in the views of selected contents.
    @Entry public var isNoteSelected: Bool = false

    /// True in the view of the content under the pointer (not one in front of it), on
    /// platforms with a pointer (Stage 3d T-4).
    @Entry public var isNoteHovered: Bool = false

    /// True in the view of the content an external drag is over (Stage 3d T-4).
    @Entry public var isNoteDropTarget: Bool = false

    /// Where, in the edited content's own coordinates, the double click that started
    /// editing landed; nil when the app started editing.
    @Entry public var noteEditingStartPoint: CGPoint? = nil

    /// Ends the note's editing; nil outside an edited content.
    @Entry public var noteEndEditing: NoteEndEditingAction? = nil
}
