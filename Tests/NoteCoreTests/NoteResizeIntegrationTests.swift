#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Resizing contents whose size follows their content: tables and fitting text.
    @Suite("Content resizing (integration)")
    @MainActor
    struct NoteResizeIntegrationTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var table: NoteTableContent?
            var text = ""
            var fontSize: CGFloat = 20
        }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            var selection: Set<String> = []
            var editing: String?
            /// When false, a resize is applied to the frame only.
            var appliesContent = true
            init() {
                items = [
                    Item(id: "table", frame: CGRect(x: 20, y: 20, width: 10, height: 10),
                         table: NoteTableContent(rows: 3, columns: 3, columnWidth: 90, rowHeight: 26, headerRowCount: 0)),
                    Item(id: "title", frame: CGRect(x: 20, y: 200, width: 10, height: 10), text: "Title"),
                ]
            }
            func binding(_ index: Int) -> Binding<NoteTableContent> {
                Binding(get: { self.items[index].table ?? NoteTableContent(rows: 1, columns: 1) }, set: { self.items[index].table = $0 })
            }
            func apply(_ edit: NoteEdit<String>) {
                if case .resize(let change) = edit, appliesContent, let index = items.firstIndex(where: { $0.id == change.id }) {
                    if items[index].table != nil {
                        items[index].table?.resize(to: change.after.size, font: .system(size: 13))
                    } else {
                        items[index].fontSize *= change.after.width / change.before.width
                    }
                }
                for change in edit.changes {
                    if let index = items.firstIndex(where: { $0.id == change.id }) { items[index].frame = change.after }
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection, editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { item in
                        if item.table != nil {
                            NoteTable(content: board.binding(0), font: .system(size: 13))
                        } else {
                            NoteTextBox(text: .constant(item.text), font: .system(size: item.fontSize), sizing: .fitSize)
                        }
                    }
                    .editable { _ in true }
                    .resizeRule { $0.table != nil ? NoteResizeRule() : NoteResizeRule(keepsAspectRatio: true) }
                }
                .onNoteEdit { board.apply($0) }
                .background(Color.white)
            }
        }

        static let size = CGSize(width: 520, height: 360)
        nonisolated(unsafe) static var eventNumber = 1_000

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 2, in: window) { board.items[0].frame.width > 10 && board.items[1].frame.width > 10 }
            return window
        }

        static func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clickCount: Int = 1, in window: NSWindow) {
            eventNumber += 1
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: point.x, y: size.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: eventNumber, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1
            ) else { preconditionFailure("Could not create a mouse event") }
            NSApplication.shared.sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }

        static func drag(from start: CGPoint, by delta: CGSize, in window: NSWindow) {
            mouse(.leftMouseDown, start, in: window)
            for step in 1...8 {
                let t = CGFloat(step) / 8
                mouse(.leftMouseDragged, CGPoint(x: start.x + delta.width * t, y: start.y + delta.height * t), in: window)
            }
            mouse(.leftMouseUp, CGPoint(x: start.x + delta.width, y: start.y + delta.height), in: window)
        }

        static func click(_ point: CGPoint, in window: NSWindow) {
            mouse(.leftMouseDown, point, in: window)
            mouse(.leftMouseUp, point, in: window)
            WindowHostedTests.waitUntil(timeout: 0.2, in: window) { false }
        }

        @Test("Resizing a table scales its grid; the frame keeps the dragged size (T-R1)", .timeLimit(.minutes(1)))
        func tableResize() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(board.items[0].frame == CGRect(x: 20, y: 20, width: 270, height: 78))
            Self.click(CGPoint(x: 100, y: 50), in: window)
            Self.drag(from: CGPoint(x: 290, y: 98), by: CGSize(width: 60, height: 40), in: window)
            WindowHostedTests.waitUntil(timeout: 0.6, in: window) { false }
            let frame = board.items[0].frame
            #expect(abs(frame.width - 330) < 0.5 && abs(frame.height - 118) < 0.5, "\(frame)")
            #expect(abs((board.items[0].table?.columnWidths.reduce(0, +) ?? 0) - 330) < 0.01)
        }

        @Test("An app that applies only the frame sees the table return to its grid", .timeLimit(.minutes(1)))
        func tableFrameOnly() {
            let board = Board()
            board.appliesContent = false
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.click(CGPoint(x: 100, y: 50), in: window)
            Self.drag(from: CGPoint(x: 290, y: 98), by: CGSize(width: 60, height: 40), in: window)
            WindowHostedTests.waitUntil(timeout: 1, in: window) { board.items[0].frame.width == 270 }
            #expect(board.items[0].frame == CGRect(x: 20, y: 20, width: 270, height: 78))
        }

        @Test("Dragging a column or row border while editing resizes it; the frame follows (T-R3)", .timeLimit(.minutes(1)))
        func borders() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            Self.mouse(.leftMouseDown, CGPoint(x: 60, y: 30), clickCount: 1, in: window)
            Self.mouse(.leftMouseUp, CGPoint(x: 60, y: 30), clickCount: 1, in: window)
            Self.mouse(.leftMouseDown, CGPoint(x: 60, y: 30), clickCount: 2, in: window)
            Self.mouse(.leftMouseUp, CGPoint(x: 60, y: 30), clickCount: 2, in: window)
            WindowHostedTests.waitUntil(in: window) { board.editing == "table" }
            #expect(board.editing == "table")
            // The first column's right border is at x = 20 + 90.
            Self.drag(from: CGPoint(x: 110, y: 60), by: CGSize(width: 30, height: 0), in: window)
            WindowHostedTests.waitUntil(timeout: 0.6, in: window) { false }
            #expect(board.items[0].table?.columnWidths == [120, 90, 90])
            #expect(board.items[0].frame.width == 300)
            // The first row's bottom border is at y = 20 + 26.
            Self.drag(from: CGPoint(x: 250, y: 46), by: CGSize(width: 0, height: 20), in: window)
            WindowHostedTests.waitUntil(timeout: 0.6, in: window) { false }
            #expect(board.items[0].table?.minimumRowHeights.first == 46)
            #expect(board.items[0].frame.height == 98)
        }

        @Test("Resizing fitting text keeps its aspect ratio; the app scales the font and the box fits it", .timeLimit(.minutes(1)))
        func fitTextResize() {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            let before = board.items[1].frame
            Self.click(CGPoint(x: before.midX, y: before.midY), in: window)
            Self.drag(from: CGPoint(x: before.maxX, y: before.maxY), by: CGSize(width: before.width, height: 0), in: window)
            WindowHostedTests.waitUntil(timeout: 0.8, in: window) { false }
            let after = board.items[1].frame
            #expect(abs(board.items[1].fontSize - 40) < 0.01, "font doubled: \(board.items[1].fontSize)")
            #expect(abs(after.width / before.width - 2) < 0.06, "\(before) -> \(after)")
            #expect(abs(after.height / before.height - 2) < 0.1, "\(before) -> \(after)")
        }
    }
}
#endif
