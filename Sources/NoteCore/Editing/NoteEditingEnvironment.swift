import CoreGraphics
import SwiftUI

extension EnvironmentValues {
    /// True for the one content that is being edited. Its view is mounted live on top
    /// of the note while this is true, so it can receive input.
    @Entry public var isNoteEditing: Bool = false

    /// True in the views of selected contents.
    @Entry public var isNoteSelected: Bool = false

    /// The viewport's zoom, given to every content's live view (1 outside a note), for the
    /// controls a content keeps at a size on the screen (Stage 3p TP-1). The content itself is
    /// drawn at the zoom.
    @Entry public var noteViewportZoom: CGFloat = 1

    /// True in the view of the content under the pointer (not one in front of it), on
    /// platforms with a pointer (Stage 3d T-4).
    @Entry public var isNoteHovered: Bool = false

    /// True in the view of the content an external drag is over (Stage 3d T-4).
    @Entry public var isNoteDropTarget: Bool = false

    /// Where, in the edited content's own coordinates, the double click that started
    /// editing landed; nil when the app started editing.
    @Entry public var noteEditingStartPoint: CGPoint? = nil

    /// How editing started (Stage 3o TT-1): 1 for a tap (`editsOnTap`), 2 for a double click;
    /// nil when the app started editing.
    @Entry public var noteEditingStartTapCount: Int? = nil

    /// The system's click or tap count of the latest press on the note, including presses on
    /// the edited content's own view (Stage 3o TT-2); nil outside an edited content.
    @Entry var notePressCount: (@MainActor @Sendable () -> Int)? = nil

    /// Gives the keys back to the note while the content stays edited, when its text input
    /// went away (Stage 3o TT-6); nil outside an edited content.
    @Entry var noteReturnKeys: (@MainActor @Sendable () -> Void)? = nil

    /// Ends the note's editing; nil outside an edited content.
    @Entry public var noteEndEditing: NoteEndEditingAction? = nil
}
