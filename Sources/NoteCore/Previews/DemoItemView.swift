#if DEBUG
import SwiftUI

/// How the demo app draws each object. Everything visual here belongs to the app;
/// NoteCore supplies `NoteTextBox` and `NoteTable` for text layout and editing.
struct DemoItemView: View {
    @Bindable var item: DemoItem
    @Environment(\.isNoteSelected) private var isSelected

    var body: some View {
        switch item.kind {
        case .sticky:
            NoteTextBox(
                text: $item.text, font: .system(size: item.fontSize, weight: .medium), color: .black.opacity(0.8),
                alignment: item.alignment, insets: item.textInsets,
                prompt: "Sticky note", sizing: item.sizing
            )
            .background {
                Rectangle()
                    .fill(item.tint.fill.gradient)
                    .shadow(color: .black.opacity(isSelected ? 0.22 : 0.12), radius: isSelected ? 7 : 2, y: isSelected ? 4 : 1)
            }
        case .title:
            NoteTextBox(
                text: $item.text, font: .system(size: item.fontSize, weight: .bold), color: item.tint.ink,
                alignment: item.alignment, prompt: "Title", sizing: item.sizing
            )
        case .text:
            NoteTextBox(
                text: $item.text, font: .system(size: item.fontSize), color: item.tint.ink,
                alignment: item.alignment, prompt: "Text", sizing: item.sizing
            )
        case .table:
            NoteTable(content: $item.table, font: item.tableFont, style: item.tableStyle)
                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        case .map:
            DemoMapView(item: item)
        case .rectangle:
            RoundedRectangle(cornerRadius: 14).fill(item.tint.fill.opacity(0.6))
        case .ellipse:
            Ellipse().fill(item.tint.fill)
        case .capsule:
            Capsule().fill(item.tint.fill)
        }
    }
}

/// A Keynote-like selection look drawn by the app: thin outlines, small square handles,
/// and the size while resizing.
/// The demo's affordances (Stage 3i UI-1): with the Keynote look its own resize handles,
/// small blue squares, and the standard joints and ports; otherwise the standard ones.
struct DemoAffordances: View {
    let context: NoteAffordanceContext<UUID>
    let keynote: Bool

    var body: some View {
        if keynote {
            ZStack(alignment: .topLeading) {
                if context.isEnabled, let content = context.resizable, !content.isEdited,
                   context.selection.phase == .idle || context.selection.phase == .resizing {
                    ForEach(NoteResizeHandle.corners, id: \.self) { handle in
                        Rectangle()
                            .fill(Color.white)
                            .overlay { Rectangle().strokeBorder(DemoSelectionLook.blue, lineWidth: 1) }
                            .frame(width: 8, height: 8)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                            .rotationEffect(content.rotation)
                            .position(content.point(of: handle))
                            .noteAffordanceDrag { point in
                                context.resize.begin(content.id, handle: handle, at: point)
                            } update: { context.resize.update(to: $0) } end: { context.resize.end() } cancel: { context.resize.cancel() }
                    }
                }
                NoteStandardAffordances(context, parts: [.joints, .ports])
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            NoteStandardAffordances(context)
        }
    }
}

enum DemoSelectionLook {
    static let blue = Color(red: 0.04, green: 0.47, blue: 1.0)

    @Sendable
    static func draw(in context: inout GraphicsContext, _ selection: NoteSelectionContext<UUID>) {
        // Selected connectors glow under their own line.
        for connector in selection.connectors {
            context.stroke(connector.path, with: .color(blue.opacity(0.3)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        }
        if let draft = selection.draft {
            let tint: Color = draft.target == nil ? blue : (draft.isAccepted ? .green : .red)
            context.stroke(draft.path, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4]))
            if let frame = draft.targetFrame {
                context.stroke(Path(frame.insetBy(dx: -2, dy: -2)), with: .color(tint), lineWidth: 1.5)
            }
        }
        var outlines = Path()
        for item in selection.items {
            outlines.addRect(item.frame.insetBy(dx: -0.5, dy: -0.5))
        }
        context.stroke(outlines, with: .color(blue), lineWidth: 1)

        // Ports of the selected object: drag from one to connect.
        var ports = Path()
        for point in selection.ports {
            ports.addEllipse(in: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9))
        }
        context.fill(ports, with: .color(.white))
        context.stroke(ports, with: .color(blue), lineWidth: 1.5)

        if let rectangle = selection.rectangle {
            context.fill(Path(rectangle), with: .color(blue.opacity(0.08)))
            context.stroke(Path(rectangle), with: .color(blue.opacity(0.6)), lineWidth: 1)
        }

        // World sizes are screen sizes divided by the zoom.
        if selection.phase == .resizing, let frame = selection.items.first?.frame {
            badge("\(Int((frame.width / selection.zoom).rounded())) × \(Int((frame.height / selection.zoom).rounded()))",
                  below: frame, in: &context)
        }
    }

    private static func badge(_ string: String, below frame: CGRect, in context: inout GraphicsContext) {
        let text = context.resolve(Text(string).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.white))
        let size = text.measure(in: CGSize(width: 400, height: 40))
        let rect = CGRect(x: frame.midX - size.width / 2 - 8, y: frame.maxY + 10, width: size.width + 16, height: size.height + 6)
        context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(.black.opacity(0.75)))
        context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
    }
}
#endif
