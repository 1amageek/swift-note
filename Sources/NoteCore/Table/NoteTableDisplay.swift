import SwiftUI

/// The display state of `NoteTable`; value-only so an unchanged table is not laid out again.
struct NoteTableDisplay: View, Equatable {
    let content: NoteTableContent
    let font: Font
    let style: NoteTableStyle
    let acceptsContents: Bool

    @Environment(\.fontResolutionContext) private var fontContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.noteFitContent) private var fit
    @Environment(\.noteContentPorts) private var declarePorts
    @Environment(\.noteContentSlots) private var declareSlots
    @State private var viewSize: CGSize = .zero

    nonisolated static func == (lhs: NoteTableDisplay, rhs: NoteTableDisplay) -> Bool {
        lhs.content == rhs.content && lhs.font == rhs.font && lhs.style == rhs.style
            && lhs.acceptsContents == rhs.acceptsContents
    }

    var body: some View {
        let natural = NoteTableLayout(content: content, font: font, style: style, fontContext: fontContext, scheme: colorScheme)
        // During a live resize the view is drawn at a size other than the content's;
        // the table fills it (T-R2). Otherwise this is the natural layout.
        let drawn = Self.differs(viewSize, natural.size)
            ? NoteTableLayout(content: content, font: font, style: style, fitting: viewSize, fontContext: fontContext, scheme: colorScheme)
            : natural
        let scheme = colorScheme
        Canvas { context, _ in
            drawn.draw(in: &context, scheme: scheme)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        .onChange(of: natural.size, initial: true) { _, size in
            fit?(size)
        }
        .onChange(of: drawn.rowEdges + [drawn.size.width], initial: true) {
            declarePorts?(drawn.rowPorts, size: drawn.size)
        }
        .onChange(of: drawn.slotDeclaration(acceptsContents: acceptsContents), initial: true) { _, declaration in
            declareSlots?(declaration.slots, size: declaration.size)
        }
        // The frame changed without the content (an app that applied a resize to the
        // frame only, or a frame set elsewhere): ask for the content's size again. The
        // note ignores this during a live resize (T-R1).
        .onChange(of: viewSize) { _, size in
            if Self.differs(size, natural.size) { fit?(natural.size) }
        }
    }

    /// True when a measured view size is known and is not the given size.
    static func differs(_ viewSize: CGSize, _ size: CGSize) -> Bool {
        viewSize.width > 0 && viewSize.height > 0
            && (abs(viewSize.width - size.width) > 0.5 || abs(viewSize.height - size.height) > 0.5)
    }
}
