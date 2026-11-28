/// How a text content and its frame relate.
public enum NoteTextSizing: Sendable, Hashable {
    /// The frame is fixed; text wraps at its width and is clipped to it.
    case fixed
    /// The width is fixed; the height follows the wrapped text.
    case fitHeight
    /// Width and height follow the text, which does not wrap.
    case fitSize
}
