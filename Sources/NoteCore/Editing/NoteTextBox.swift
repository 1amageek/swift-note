import SwiftUI

/// A text content: laid-out text normally, a live editor while the note edits it.
///
/// ```swift
/// Note(editing: $editing) {
///     NoteContents(items, frame: \.frame) { item in
///         NoteTextBox(text: Bindable(item).text, font: .title, color: .indigo,
///                     alignment: .center, insets: EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12),
///                     sizing: .fitHeight)
///             .background(.yellow.opacity(0.3), in: .rect(cornerRadius: 8))   // the app's design
///     }
///     .editable { $0.isText }
/// }
/// .onNoteEdit { model.apply($0) }   // includes .autoResize for fitting text
/// ```
///
/// Text is laid out with TextKit 2 for display, measurement and editing alike
/// (`NoteTextLayout`). The app decides the look (font, color, alignment, insets, and any
/// background around the box); insets are part of the box, so fitting sizes include them.
/// The note never writes text; typing goes through `text`.
///
/// A `.fitSize` box is usually resized with `NoteResizeRule(keepsAspectRatio: true)`:
/// while it is resized the text is drawn scaled to the width inside the insets, and the
/// app applies the `.resize` edit by scaling its font size by
/// `NoteTextBox.fontScale(resizing:to:insets:)`; the box then fits the text at the new
/// size, at the dragged width (insets do not scale).
public struct NoteTextBox: View {

    @Binding private var text: String
    private let style: NoteTextStyle

    @Environment(\.isNoteEditing) private var isEditing

    public init(
        text: Binding<String>,
        font: Font = .body,
        color: Color? = nil,
        alignment: TextAlignment = .leading,
        insets: EdgeInsets = EdgeInsets(),
        prompt: String = "",
        sizing: NoteTextSizing = .fixed,
        lead: NoteTextLead? = nil
    ) {
        self._text = text
        self.style = NoteTextStyle(font: font, color: color, alignment: alignment, insets: insets, prompt: prompt, sizing: sizing, lead: lead)
    }

    /// The factor a `.fitSize` box's font size is scaled by when the box is resized from
    /// `before` to `after` (T-R4): the ratio of the widths inside the insets, the same
    /// scale the box draws its text at during the resize. 1 for sizes with no room
    /// inside the insets.
    public static func fontScale(resizing before: CGSize, to after: CGSize, insets: EdgeInsets = EdgeInsets()) -> CGFloat {
        let horizontal = insets.leading + insets.trailing
        let from = before.width - horizontal, to = after.width - horizontal
        guard from > 0, to > 0, from.isFinite, to.isFinite else { return 1 }
        return to / from
    }

    public var body: some View {
        if isEditing {
            NoteTextEditor(text: $text, style: style)
                .padding(style.insets)
        } else {
            // A `Binding(get:set:)` built by the app is a new value on every update, so
            // anything that holds it is re-evaluated whenever the note is. The display
            // holds only values and compares equal while they are unchanged.
            NoteTextDisplay(text: text, style: style).equatable()
        }
    }
}

/// The look of a text box, shared by its display and its editor.
struct NoteTextStyle: Sendable, Equatable {
    var font: Font
    var color: Color?
    var alignment: TextAlignment
    var insets: EdgeInsets
    var prompt: String
    var sizing: NoteTextSizing
    /// The first paragraph's own font and color (Stage 3q); nil: one style for all.
    var lead: NoteTextLead? = nil

    var wraps: Bool { sizing != .fitSize }

    /// The scale a `.fitSize` box draws text that uses `used` at, in a box of `boxWidth`
    /// (during a live resize): the box's width inside the insets over the text's.
    func previewScale(used: CGSize, boxWidth: CGFloat) -> CGFloat {
        guard sizing == .fitSize, boxWidth > 0, used.width > 0 else { return 1 }
        let inside = boxWidth - insets.leading - insets.trailing
        guard inside > 0 else { return 1 }
        // Within layout rounding the text is drawn as laid out.
        return abs(inside - used.width) <= 0.5 ? 1 : inside / used.width
    }

    /// The size a fitting box needs for text that uses `used`, inside a box of `width`.
    func fitSize(used: CGSize, boxWidth: CGFloat) -> CGSize? {
        switch sizing {
        case .fixed:
            return nil
        case .fitHeight:
            // Wrapped text can be narrower than its wrapping width; the box keeps its width.
            guard boxWidth > 0 else { return nil }
            return CGSize(width: boxWidth, height: used.height + insets.top + insets.bottom)
        case .fitSize:
            return CGSize(width: used.width + insets.leading + insets.trailing, height: used.height + insets.top + insets.bottom)
        }
    }
}

/// The display state of `NoteTextBox`: TextKit 2 layout drawn into a Canvas, and the
/// size request for fitting modes.
private struct NoteTextDisplay: View, Equatable {
    let text: String
    let style: NoteTextStyle

    @Environment(\.fontResolutionContext) private var fontContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteFitContent) private var fit
    @State private var width: CGFloat = 0

    nonisolated static func == (lhs: NoteTextDisplay, rhs: NoteTextDisplay) -> Bool {
        lhs.text == rhs.text && lhs.style == rhs.style
    }

    var body: some View {
        let isPrompt = text.isEmpty
        let attributes = NoteTextAttributes(style, fontContext: fontContext, scheme: colorScheme, secondary: isPrompt)
        let textWidth = max(1, width - style.insets.leading - style.insets.trailing)
        let layout = NoteTextLayout(
            attributed: attributes.attributedString(isPrompt ? style.prompt : text),
            width: style.wraps ? textWidth : nil
        )
        // An empty box still needs one line of height: the lead's when it has one (TL-4).
        let used = isPrompt && style.prompt.isEmpty
            ? NoteTextLayout(attributed: attributes.attributedString(" "), width: nil).usedSize
            : layout.usedSize
        let origin = CGPoint(x: style.insets.leading, y: style.insets.top)
        // A fitting-size box drawn wider than its text (during a live resize with a
        // locked aspect ratio) shows the text scaled to the box.
        let fitted = style.fitSize(used: used, boxWidth: width)
        let scale = style.previewScale(used: used, boxWidth: width)
        return Canvas { context, _ in
            context.withCGContext { cg in
                // Insets stay as they are; only the text scales.
                cg.translateBy(x: origin.x, y: origin.y)
                cg.scaleBy(x: scale, y: scale)
                layout.draw(in: cg)
            }
        }
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: style.fitSize(used: used, boxWidth: width), initial: true) { _, size in
            if let size, let fit { fit(size) }
        }
        // A fitting-size box whose frame changed without its text (the font was not
        // scaled) asks for the text's size again; ignored during a live resize.
        .onChange(of: width) { _, width in
            if style.sizing == .fitSize, let size = fitted, abs(size.width - width) > 0.5, let fit { fit(size) }
        }
    }
}
