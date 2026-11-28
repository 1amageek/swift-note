#if os(macOS)
import AppKit
import Observation
import Synchronization
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// The app owns the look: decorations, accessories, selection state, text and table styles.
    @Suite("Note appearance (integration)")
    @MainActor
    struct NoteAppearanceTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        /// Records what the app's decoration drawer receives; the drawer is `@Sendable`.
        final class DecorationRecorder: Sendable {
            let contexts = Mutex<[NoteSelectionContext<String>]>([])
            var last: NoteSelectionContext<String>? { contexts.withLock { $0.last } }
        }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "a", frame: CGRect(x: 40, y: 40, width: 100, height: 60)),
                Item(id: "b", frame: CGRect(x: 200, y: 40, width: 100, height: 60)),
            ]
            var selection: Set<String> = []
            var selectedSeen: Set<String> = []
            var accessoryBounds: CGRect?
        }

        enum Decoration { case standard, none, recorder(DecorationRecorder) }

        struct BoardView: View {
            @Bindable var board: Board
            let decoration: Decoration
            var body: some View {
                decorated.background(Color.white)
            }

            private var decorated: Note<String, NoteContents<[Item], ContentProbe>> {
                let note = Note(selection: $board.selection) {
                    NoteContents(board.items, frame: \.frame) { item in
                        ContentProbe(id: item.id, board: board)
                    }
                }
                .noteSelectionAccessory { selection in
                        Color.clear.onAppear { board.accessoryBounds = selection.bounds }
                            .onChange(of: selection.bounds) { _, bounds in board.accessoryBounds = bounds }
                    }
                switch decoration {
                case .standard:
                    return note
                case .none:
                    return note.noteSelectionDecoration(nil)
                case .recorder(let recorder):
                    return note.noteSelectionDecoration { _, selection in
                        recorder.contexts.withLock { $0.append(selection) }
                    }
                }
            }
        }

        /// A content that reports whether the note tells it it is selected.
        struct ContentProbe: View {
            let id: String
            let board: Board
            @Environment(\.isNoteSelected) private var isSelected
            var body: some View {
                Color.white
                    .onChange(of: isSelected, initial: true) { _, selected in
                        if selected { board.selectedSeen.insert(id) } else { board.selectedSeen.remove(id) }
                    }
            }
        }

        final class FirstMouseHostingView<V: View>: NSHostingView<V> {
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        }

        static let size = CGSize(width: 400, height: 300)

        static func makeWindow<V: View>(_ view: V) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = FirstMouseHostingView(rootView: view)
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
            return window
        }

        static func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { preconditionFailure("Could not create a mouse event") }
            NSApplication.shared.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        /// Saturated (colored, not gray) pixels inside `rect`: their count and bounds in points.
        static func colored(in window: NSWindow, rect: CGRect) -> (count: Int, bounds: CGRect?) {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return (0, nil) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            var count = 0
            var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.saturationComponent > 0.3 {
                        count += 1
                        minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                    }
                }
            }
            guard count > 0 else { return (0, nil) }
            let bounds = CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                                width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
            return (count, bounds)
        }

        static func coloredPixels(in window: NSWindow, rect: CGRect) -> Int {
            colored(in: window, rect: rect).count
        }

        @Test("The drawer receives the selection: frames, handles, phases and the rectangle", .timeLimit(.minutes(1)))
        func drawerContext() {
            let board = Board()
            let recorder = DecorationRecorder()
            let window = Self.makeWindow(BoardView(board: board, decoration: .recorder(recorder)))
            defer { window.close() }
            Self.mouse(.leftMouseDown, CGPoint(x: 90, y: 70), in: window)
            Self.mouse(.leftMouseUp, CGPoint(x: 90, y: 70), in: window)
            WindowHostedTests.waitUntil(in: window) { recorder.last?.handles.count == 4 }
            let idle = recorder.last
            #expect(idle?.phase == .idle)
            #expect(idle?.items.map(\.id) == ["a"])
            #expect(idle?.items.first?.frame == CGRect(x: 40, y: 40, width: 100, height: 60))
            #expect(Set(idle?.handles ?? []) == [CGPoint(x: 40, y: 40), CGPoint(x: 140, y: 40), CGPoint(x: 40, y: 100), CGPoint(x: 140, y: 100)])

            Self.mouse(.leftMouseDown, CGPoint(x: 90, y: 70), in: window)
            Self.mouse(.leftMouseDragged, CGPoint(x: 100, y: 80), in: window)
            WindowHostedTests.waitUntil(in: window) { recorder.last?.phase == .dragging }
            #expect(recorder.last?.handles.isEmpty == true)
            #expect(recorder.last?.items.first?.frame.minX == 50, "outlines follow the drag in the same pass")
            Self.mouse(.leftMouseUp, CGPoint(x: 100, y: 80), in: window)

            Self.mouse(.leftMouseDown, CGPoint(x: 180, y: 200), in: window)
            Self.mouse(.leftMouseDragged, CGPoint(x: 320, y: 20), in: window)
            WindowHostedTests.waitUntil(in: window) { recorder.last?.phase == .selectingRectangle }
            #expect(recorder.last?.rectangle == CGRect(x: 180, y: 20, width: 140, height: 180))
            #expect(recorder.last?.items.map(\.id) == ["b"])
            Self.mouse(.leftMouseUp, CGPoint(x: 320, y: 20), in: window)
        }

        @Test("The standard look is drawn by default and nothing is drawn with nil; handles are views either way (Stage 3h RH-5)", .timeLimit(.minutes(1)))
        func standardAndNone() {
            for decoration in [Decoration.standard, .none] {
                let board = Board()
                board.selection = ["a"]
                let window = Self.makeWindow(BoardView(board: board, decoration: decoration))
                defer { window.close() }
                WindowHostedTests.waitUntil(timeout: 0.5, in: window) { false }
                // The outline sits on the content's border; this band of the top edge is
                // clear of the corner handles.
                let border = CGRect(x: 60, y: 34, width: 60, height: 12)
                let colored = Self.coloredPixels(in: window, rect: border)
                // The handle views (the standard style) sit on the corners in both cases.
                let corner = Self.coloredPixels(in: window, rect: CGRect(x: 34, y: 34, width: 12, height: 12))
                if case .standard = decoration {
                    #expect(colored > 20, "the standard outline is drawn")
                } else {
                    #expect(colored == 0, "nothing is drawn with a nil decoration")
                }
                #expect(corner > 0, "the handle view is drawn")
            }
        }

        @Test("Contents learn their selection; the accessory receives the selection bounds", .timeLimit(.minutes(1)))
        func selectionReachesApp() {
            let board = Board()
            let window = Self.makeWindow(BoardView(board: board, decoration: .standard))
            defer { window.close() }
            board.selection = ["b"]
            WindowHostedTests.waitUntil(in: window) { board.selectedSeen == ["b"] && board.accessoryBounds != nil }
            #expect(board.selectedSeen == ["b"])
            #expect(board.accessoryBounds == CGRect(x: 200, y: 40, width: 100, height: 60))
            board.selection = []
            WindowHostedTests.waitUntil(in: window) { board.selectedSeen.isEmpty }
            #expect(board.selectedSeen.isEmpty)
        }
    }

    /// The app's text and table styles.
    @Suite("Note styles (integration)")
    @MainActor
    struct NoteStyleTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            init(frame: CGRect) { items = [Item(id: "t", frame: frame)] }
            func apply(_ edit: NoteEdit<String>) {
                for change in edit.changes { items[0].frame = change.after }
            }
        }

        static func fitted(text: String, insets: EdgeInsets, sizing: NoteTextSizing) -> CGRect {
            let board = Board(frame: CGRect(x: 20, y: 20, width: 200, height: 10))
            let view = Note {
                NoteContents(board.items, frame: \.frame) { _ in
                    NoteTextBox(text: .constant(text), font: .system(size: 13), insets: insets, sizing: sizing)
                }
            }
            .onNoteEdit { board.apply($0) }
            let window = NoteAppearanceTests.makeWindow(view)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.height > 10 }
            WindowHostedTests.waitUntil(timeout: 0.3, in: window) { false }
            return board.items[0].frame
        }

        @Test("Insets are part of a fitting text box", .timeLimit(.minutes(1)))
        func insetsFit() {
            let plain = Self.fitted(text: "Hello", insets: EdgeInsets(), sizing: .fitSize)
            let padded = Self.fitted(text: "Hello", insets: EdgeInsets(top: 8, leading: 10, bottom: 6, trailing: 12), sizing: .fitSize)
            #expect(abs(padded.width - (plain.width + 22)) < 0.5)
            #expect(abs(padded.height - (plain.height + 14)) < 0.5)
            let tall = Self.fitted(text: "Hello", insets: EdgeInsets(top: 8, leading: 0, bottom: 6, trailing: 0), sizing: .fitHeight)
            #expect(tall.width == 200)
            #expect(abs(tall.height - (plain.height + 14)) < 0.5)
        }

        @Test("Center alignment centers the text; a color reaches the glyphs", .timeLimit(.minutes(1)))
        func alignmentAndColor() {
            let board = Board(frame: CGRect(x: 20, y: 20, width: 300, height: 40))
            let view = Note {
                NoteContents(board.items, frame: \.frame) { _ in
                    NoteTextBox(text: .constant("Centered"), font: .system(size: 20), color: .red, alignment: .center)
                }
            }
            .background(Color.white)
            let window = NoteAppearanceTests.makeWindow(view)
            defer { window.close() }
            let box = CGRect(x: 20, y: 20, width: 300, height: 40)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { NoteAppearanceTests.colored(in: window, rect: box).count > 20 }
            guard let ink = NoteAppearanceTests.colored(in: window, rect: box).bounds else {
                Issue.record("no red glyphs drawn")
                return
            }
            #expect(abs(ink.midX - box.midX) <= 1.5, "centered: \(ink)")
            #expect(ink.width < 200, "the text is narrower than the box, so centering is observable: \(ink)")
        }

        @Test("Table padding sets the row height; a zero grid width draws no grid", .timeLimit(.minutes(1)))
        func tableStyle() {
            let context = EnvironmentValues().fontResolutionContext
            var table = NoteTableContent(rows: 1, columns: 2, columnWidth: 80, rowHeight: 1, headerRowCount: 0)
            table[0, 0] = "x"
            let tight = NoteTableLayout(content: table, font: .system(size: 13), style: NoteTableStyle(cellPadding: CGSize(width: 2, height: 2)), fontContext: context, scheme: .light)
            let loose = NoteTableLayout(content: table, font: .system(size: 13), style: NoteTableStyle(cellPadding: CGSize(width: 2, height: 12)), fontContext: context, scheme: .light)
            #expect(loose.rowHeights[0] - tight.rowHeights[0] == 20)
            #expect(loose.textRect(NoteTableCell(row: 0, column: 0)).minY == 12)

            let board = Board(frame: CGRect(x: 20, y: 20, width: 160, height: 40))
            let view = Note {
                NoteContents(board.items, frame: \.frame) { _ in
                    NoteTable(content: .constant(NoteTableContent(rows: 2, columns: 2, columnWidth: 80, rowHeight: 20, headerRowCount: 0)),
                              style: NoteTableStyle(gridColor: .red, gridLineWidth: 0))
                }
            }
            .background(Color.white)
            let window = NoteAppearanceTests.makeWindow(view)
            defer { window.close() }
            WindowHostedTests.waitUntil(timeout: 0.5, in: window) { false }
            #expect(NoteAppearanceTests.coloredPixels(in: window, rect: CGRect(x: 15, y: 15, width: 170, height: 50)) == 0)
        }
    }
}
#endif
