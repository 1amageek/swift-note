#if DEBUG
import NoteCore
import Observation
import SwiftUI

/// A note with ink, as an app builds it: the app owns the strokes and undo and draws its
/// own tool bar; Ink draws and takes Apple Pencil. On iPad, Pencil draws and one finger
/// selects and moves cards; two fingers pan and zoom. On the Mac the ink is shown.
@MainActor
@Observable
final class InkDemoModel {
    struct Card: Identifiable, Hashable {
        let id: String
        var frame: CGRect
        var title: String
        /// A widget with its own controls takes Pencil itself.
        var takesPencil = false
    }

    var cards = [
        Card(id: "plan", frame: CGRect(x: 60, y: 60, width: 220, height: 120), title: "Plan"),
        Card(id: "notes", frame: CGRect(x: 340, y: 60, width: 220, height: 120), title: "Notes"),
        Card(id: "widget", frame: CGRect(x: 60, y: 240, width: 220, height: 110), title: "Widget (takes Pencil)", takesPencil: true),
    ]
    var strokes: [InkStroke] = InkDemoModel.seed()
    var selection: Set<String> = []
    var viewport = Viewport()
    @ObservationIgnored var undoManager: UndoManager?

    /// Applies an ink edit and registers its inverse (Ink registers no undo).
    func apply(_ edit: InkEdit) {
        switch edit {
        case .add(let stroke):
            strokes.append(stroke)
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.apply(.erase([stroke])) }
            }
            undoManager?.setActionName("Draw")
        case .erase(let removed):
            let ids = Set(removed.map(\.id))
            strokes.removeAll { ids.contains($0.id) }
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated {
                    for stroke in removed { model.apply(.add(stroke)) }
                }
            }
            undoManager?.setActionName("Erase")
        case .split(let splits):
            // Each touched stroke is replaced in place by its pieces, keeping the order.
            let before = strokes
            let pieces = Dictionary(uniqueKeysWithValues: splits.map { ($0.original.id, $0.pieces) })
            strokes = strokes.flatMap { pieces[$0.id] ?? [$0] }
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.strokes = before }
            }
            undoManager?.setActionName("Erase")
        }
    }

    func apply(_ edit: NoteEdit<String>) {
        for change in edit.changes {
            if let index = cards.firstIndex(where: { $0.id == change.id }) { cards[index].frame = change.after }
        }
    }

    /// A handwritten-looking underline and check mark.
    static func seed() -> [InkStroke] {
        func wave(_ x0: CGFloat, _ y: CGFloat, _ length: CGFloat) -> [InkSample] {
            (0..<60).map { i in
                let t = CGFloat(i) / 59
                return InkSample(location: CGPoint(x: x0 + length * t, y: y + sin(t * 9) * 3), timeOffset: Double(i) / 240,
                                 force: 0.4 + 0.5 * sin(Double(t) * .pi))
            }
        }
        let check: [InkSample] = (0..<40).map { i in
            let t = CGFloat(i) / 39
            let point = t < 0.35
                ? CGPoint(x: 600 + t / 0.35 * 18, y: 90 + t / 0.35 * 22)
                : CGPoint(x: 618 + (t - 0.35) / 0.65 * 40, y: 112 - (t - 0.35) / 0.65 * 50)
            return InkSample(location: point, timeOffset: Double(i) / 240, force: 0.7)
        }
        return [
            InkStroke(kind: .pen, color: .black, width: 3, samples: wave(70, 200, 200)),
            InkStroke(kind: .marker, color: InkColor(red: 1, green: 0.85, blue: 0, alpha: 0.4), width: 18, samples: wave(350, 300, 190)),
            InkStroke(kind: .pen, color: InkColor(red: 0.85, green: 0.1, blue: 0.1), width: 4, samples: check),
        ]
    }
}

struct InkDemo: View {
    @State private var model = InkDemoModel()
    @State private var ink = InkLayer()
    @State private var tool = 0
    @Environment(\.undoManager) private var undoManager

    private static let tools: [(String, String, InkInput)] = [
        ("Pen", "pencil.tip", .draw(.pen())),
        ("Red", "pencil.tip", .draw(.pen(InkColor(red: 0.85, green: 0.1, blue: 0.1), width: 3))),
        ("Marker", "highlighter", .draw(.marker())),
        ("Stroke eraser", "eraser", .erase(.vector(width: 28))),
        ("Pixel eraser", "eraser.line.dashed", .erase(.bitmap(width: 16))),
        ("Fixed eraser", "eraser.line.dashed", .erase(.fixedWidthBitmap(width: 24))),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Tool", selection: $tool) {
                    ForEach(Self.tools.indices, id: \.self) { index in
                        Label(Self.tools[index].0, systemImage: Self.tools[index].1).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 640)
                #if os(macOS)
                Toggle("Mouse draws", isOn: Binding(get: { ink.allowsPointerDrawing }, set: { ink.allowsPointerDrawing = $0 }))
                    .fixedSize()
                #else
                Toggle("Finger draws", isOn: Binding(get: { ink.allowsFingerDrawing }, set: { ink.allowsFingerDrawing = $0 }))
                    .fixedSize()
                #endif
                Spacer()
                Text("\(model.strokes.count) strokes").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            .background(.bar)
            Divider()
            Note(selection: $model.selection, viewport: $model.viewport) {
                NoteContents(model.cards, frame: \.frame) { card in
                    RoundedRectangle(cornerRadius: 12)
                        .fill(card.takesPencil ? Color(red: 0.9, green: 0.95, blue: 1) : Color(white: 0.95))
                        .overlay(alignment: .topLeading) {
                            Text(card.title).font(.headline).foregroundStyle(Color(white: 0.15)).padding(12)
                        }
                }
                .takesPencil(\.takesPencil)
            }
            .onNoteEdit { model.apply($0) }
            .noteInk(ink, strokes: model.strokes) { model.apply($0) }
            // Adaptive ink (near-black) follows the appearance, so the surface does too.
            .background(.background)
        }
        .onChange(of: tool, initial: true) { _, index in ink.input = Self.tools[index].2 }
        .onChange(of: undoManager, initial: true) { _, manager in model.undoManager = manager }
        .onAppear {
            ink.onPencilAction = { action in
                // The app performs the user's preferred action; here: toggle the eraser.
                guard action.preference == .switchEraser else { return }
                tool = tool == 3 ? 0 : 3
            }
        }
    }
}

#Preview("Ink") {
    InkDemo()
        .frame(minWidth: 700, minHeight: 500)
}
#endif
