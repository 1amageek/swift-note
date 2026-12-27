#if DEBUG
import SwiftUI

/// A complete board built on NoteCore, as an app would build it: the app owns the data,
/// the look, undo, panels and commands; `Note` provides placement, selection, moving,
/// resizing, editing and fast scrolling.
struct DemoBoardView: View {
    @State private var board: DemoBoard
    @State private var didFit = false
    @Environment(\.undoManager) private var undoManager

    init(board: DemoBoard = .launchPlan()) {
        _board = State(initialValue: board)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                DemoInsertButtons(board: board)
                Spacer(minLength: 16)
                DemoViewControls(board: board)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
            HStack(spacing: 0) {
                ZStack {
                    DemoDotGrid(viewport: board.viewport)
                    note
                }
                .background(Color(white: 0.97))
                .clipped()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    board.canvasSize = size
                    if !didFit, size.width > 0 {
                        didFit = true
                        board.fit()
                    }
                }
                Divider()
                DemoInspector(board: board)
            }
            Divider()
            DemoStatus(board: board)
                .background(.bar)
        }
        .onChange(of: undoManager, initial: true) { _, manager in
            board.undoManager = manager
        }
    }

    private var note: some View {
        Note(selection: $board.selection, editing: $board.editing, viewport: $board.viewport) {
            NoteContents(board.items, frame: \.frame) { item in
                DemoItemView(item: item)
            }
            .editable { !$0.kind.isShape }
            .resizeRule { item in
                switch item.kind {
                case .table: NoteResizeRule(minimumSize: CGSize(width: 60, height: 30))
                case .map: NoteResizeRule(minimumSize: CGSize(width: 120, height: 90))
                case .sticky, .title, .text:
                    item.sizing == .fitSize
                        ? NoteResizeRule(minimumSize: CGSize(width: 20, height: 10), keepsAspectRatio: true)
                        : NoteResizeRule(minimumSize: CGSize(width: 40, height: 20))
                default: NoteResizeRule(minimumSize: CGSize(width: 40, height: 30))
                }
            }
            .connectable { !$0.kind.isShape }
            NoteConnectors(board.links, connection: \.connection, label: \.label)
                .route(by: \.route)
                .cornerRadius(by: \.cornerRadius)
                .stroke(Color(white: 0.4), lineWidth: 1.5)
        }
        .noteSelectionDecoration(board.usesKeynoteLook ? DemoSelectionLook.draw : { context, selection in
            NoteSelectionDecoration.drawStandard(in: &context, selection)
        })
        .noteAffordances { context in DemoAffordances(context: context, keynote: board.usesKeynoteLook) }
        .noteSelectionAccessory { selection in
            DemoSelectionBar(board: board, selection: selection)
        }
        .onNoteEdit { board.apply($0) }
        .onNoteInteraction { board.noteInteraction($0) }
        .onNoteTap { board.tap($0) }
    }
}

/// The app's background: dots that move and scale with the viewport.
struct DemoDotGrid: View {
    let viewport: Viewport

    var body: some View {
        Canvas { context, size in
            var spacing: CGFloat = 24 * viewport.zoom
            while spacing < 12 { spacing *= 2 }
            let start = CGPoint(
                x: viewport.offset.x.truncatingRemainder(dividingBy: spacing) - spacing,
                y: viewport.offset.y.truncatingRemainder(dividingBy: spacing) - spacing
            )
            var dots = Path()
            var y = start.y
            while y < size.height {
                var x = start.x
                while x < size.width {
                    dots.addRect(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                    x += spacing
                }
                y += spacing
            }
            context.fill(dots, with: .color(.black.opacity(0.14)))
        }
        .allowsHitTesting(false)
    }
}

#Preview("Board") {
    DemoBoardView()
        .frame(minWidth: 1100, minHeight: 720)
}
#endif
