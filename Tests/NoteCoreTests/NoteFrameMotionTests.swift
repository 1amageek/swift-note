#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3l on a real `Note`: where a black box is drawn while the app lays it out.
    @Suite("Frame motion (integration)")
    @MainActor
    struct NoteFrameMotionTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable { let id: String; var frame: CGRect; var parent: String?; var color: Color = .black; var isBelow = false }

        @MainActor
        @Observable
        final class Board {
            var items: [Item]
            var revision = 0
            /// Where the app puts what is dropped.
            var place: CGPoint?
            var selection: Set<String> = []
            @ObservationIgnored var edits: [NoteEdit<String>] = []

            init(_ items: [Item]) { self.items = items }

            func frame(_ id: String) -> CGRect? { items.first { $0.id == id }?.frame }

            func set(_ id: String, _ origin: CGPoint, size: CGSize? = nil, moves: Bool) {
                guard let index = items.firstIndex(where: { $0.id == id }) else { return }
                items[index].frame = CGRect(origin: origin, size: size ?? items[index].frame.size)
                if moves { revision += 1 }
            }

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    set(change.id, place ?? change.after.origin, moves: place != nil)
                }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(selection: $board.selection) {
                    NoteContents(board.items, frame: \.frame) { item in
                        item.color.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .parent(\.parent)
                    .behindConnectors { $0.isBelow }
                    .animatesSize { $0.isBelow }
                }
                .noteFrameAnimation(.linear(duration: 0.8), value: board.revision)
                .noteSelectionDecoration(nil)
                .onNoteEdit { board.apply($0) }
                .background(.white)
            }
        }

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            Base.settle(window)
            return window
        }

        static func ink(_ window: NSWindow) -> CGRect? { inkBounds(of: window, in: CGRect(origin: .zero, size: Base.size)) }

        static func wait(_ seconds: TimeInterval, _ window: NSWindow) {
            WindowHostedTests.waitUntil(timeout: seconds, in: window) { false }
        }

        @Test("A frame changed with the app's value is moved to and ends exactly there; without it, it is there at once (M-1)", .timeLimit(.minutes(1)))
        func moves() throws {
            let board = Board([Item(id: "a", frame: CGRect(x: 20, y: 100, width: 40, height: 40))])
            let window = Self.makeWindow(board)
            defer { window.close() }
            #expect(try #require(Self.ink(window)).minX == 20, "the first frames are drawn at once")
            board.set("a", CGPoint(x: 320, y: 100), moves: true)
            Self.wait(0.35, window)
            let middle = try #require(Self.ink(window))
            #expect(middle.minX > 60 && middle.minX < 300 && abs(middle.width - 40) <= 2, "\(middle)")
            #expect(board.frame("a")?.minX == 320)
            Self.wait(0.9, window)
            #expect(try #require(Self.ink(window)) == CGRect(x: 320, y: 100, width: 40, height: 40))
            board.set("a", CGPoint(x: 20, y: 100), moves: false)
            Base.settle(window)
            #expect(try #require(Self.ink(window)).minX == 20)
            #expect(board.edits.isEmpty, "a motion reports nothing")
        }

        @Test("A change during a motion goes on from where the content is (M-2)", .timeLimit(.minutes(1)))
        func replaced() throws {
            let board = Board([Item(id: "a", frame: CGRect(x: 20, y: 100, width: 40, height: 40))])
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.set("a", CGPoint(x: 320, y: 100), moves: true)
            Self.wait(0.4, window)
            let turned = try #require(Self.ink(window)).minX
            board.set("a", CGPoint(x: 20, y: 100), moves: true)
            Self.wait(0.12, window)
            let after = try #require(Self.ink(window)).minX
            #expect(after <= turned + 70 && after > 40, "from \(turned) to \(after)")
            Self.wait(1.2, window)
            #expect(try #require(Self.ink(window)).minX == 20)
        }

        @Test("What is dropped goes from the drop to the place the app gives it, and the edit names the app's frame (M-2)", .timeLimit(.minutes(1)))
        func dropped() throws {
            let board = Board([Item(id: "a", frame: CGRect(x: 20, y: 100, width: 40, height: 40))])
            board.place = CGPoint(x: 40, y: 100)
            let window = Self.makeWindow(board)
            defer { window.close() }
            Base.mouse(.leftMouseDown, CGPoint(x: 40, y: 120), in: window)
            for x in stride(from: 60, through: 340, by: 40) { Base.mouse(.leftMouseDragged, CGPoint(x: x, y: 120), in: window) }
            Base.mouse(.leftMouseUp, CGPoint(x: 340, y: 120), in: window)
            Self.wait(0.15, window)
            let after = try #require(Self.ink(window))
            #expect(after.minX > 150, "it starts at the drop, not at its old or new place: \(after)")
            #expect(board.frame("a")?.minX == 40 && board.edits.first?.changes.first?.before.minX == 20)
            Self.wait(1.1, window)
            #expect(try #require(Self.ink(window)).minX == 40)
        }

        @Test("A content whose size moves is drawn with its resting descendants above it (M-3)", .timeLimit(.minutes(1)))
        func descendants() throws {
            let board = Board([
                Item(id: "parent", frame: CGRect(x: 10, y: 10, width: 120, height: 120), color: .yellow, isBelow: true),
                Item(id: "child", frame: CGRect(x: 40, y: 40, width: 40, height: 40), parent: "parent"),
            ])
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.set("parent", CGPoint(x: 10, y: 10), size: CGSize(width: 360, height: 240), moves: true)
            for _ in 0..<5 {
                Self.wait(0.1, window)
                #expect(Self.ink(window) == CGRect(x: 40, y: 40, width: 40, height: 40), "it stays visible")
            }
            Self.wait(0.8, window)
            #expect(Self.ink(window) == CGRect(x: 40, y: 40, width: 40, height: 40))
        }

        @Test("While the user drags, another content the app moves goes there; the dragged one stays at the pointer (MD-2)", .timeLimit(.minutes(1)))
        func duringDrag() throws {
            let board = Board([
                Item(id: "a", frame: CGRect(x: 20, y: 40, width: 40, height: 40)),
                Item(id: "b", frame: CGRect(x: 20, y: 200, width: 40, height: 40)),
            ])
            let window = Self.makeWindow(board)
            defer { window.close() }
            let dragged = CGRect(x: 0, y: 20, width: Base.size.width, height: 80)
            let other = CGRect(x: 0, y: 180, width: Base.size.width, height: 80)
            Base.mouse(.leftMouseDown, CGPoint(x: 40, y: 60), in: window)
            for x in stride(from: 60, through: 140, by: 20) { Base.mouse(.leftMouseDragged, CGPoint(x: x, y: 60), in: window) }
            // The app makes room for it: b moves while a is held.
            board.set("b", CGPoint(x: 320, y: 200), moves: true)
            Self.wait(0.35, window)
            let middle = try #require(WindowHostedTests.inkBounds(of: window, in: other))
            #expect(middle.minX > 60 && middle.minX < 300, "on its way: \(middle)")
            #expect(try #require(WindowHostedTests.inkBounds(of: window, in: dragged)).minX == 120, "the dragged one is at the pointer")
            Self.wait(0.9, window)
            #expect(try #require(WindowHostedTests.inkBounds(of: window, in: other)).minX == 320)
            #expect(try #require(WindowHostedTests.inkBounds(of: window, in: dragged)).minX == 120)
            Base.mouse(.leftMouseUp, CGPoint(x: 140, y: 60), in: window)
            Base.settle(window)
            #expect(board.edits.count == 1 && board.frame("a")?.minX == 120)
        }

        @Test("An operation during a motion acts on the app's frames (M-4)", .timeLimit(.minutes(1)))
        func operation() throws {
            let board = Board([Item(id: "a", frame: CGRect(x: 20, y: 100, width: 40, height: 40))])
            let window = Self.makeWindow(board)
            defer { window.close() }
            board.set("a", CGPoint(x: 300, y: 100), moves: true)
            Self.wait(0.1, window)
            Base.drag(from: CGPoint(x: 320, y: 120), to: CGPoint(x: 320, y: 200), in: window)
            #expect(board.edits.count == 1 && board.edits.first?.changes.first?.before == CGRect(x: 300, y: 100, width: 40, height: 40))
            Self.wait(1, window)
            #expect(try #require(Self.ink(window)).origin == CGPoint(x: 300, y: 180))
        }
    }
}
#endif
