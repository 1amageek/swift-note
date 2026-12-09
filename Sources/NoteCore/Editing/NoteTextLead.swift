import SwiftUI

/// A text box's lead paragraph: the text up to and including the first line break, drawn,
/// measured and edited in its own font and color (Stage 3q, TL-1). An app whose card shows a
/// title above its body edits both in one text, as they look.
public struct NoteTextLead: Sendable, Equatable {
    public var font: Font
    /// Nil: the label color.
    public var color: Color?
    /// The space between the lead and the next paragraph.
    public var spacingAfter: CGFloat

    public init(font: Font, color: Color? = nil, spacingAfter: CGFloat = 0) {
        self.font = font
        self.color = color
        self.spacingAfter = spacingAfter
    }
}
