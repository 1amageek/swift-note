#if os(macOS)
import AppKit
import Observation
import Synchronization
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// Stage 3b rotation on a real `Note` (RT-2, RT-3, RT-5, RT-6).
    @Suite("Note rotation (integration)")
    @MainActor
    struct NoteRotationIntegrationTests {
        typealias Base = NoteInteractionIntegrationTests

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
            var angle: Angle
        }

        @MainActor
        @Observable
        final class Board {
            // A 120 x 30 bar rotated 90° about (160, 115): drawn over x 145...175, y 55...175.
            var items = [Item(id: "bar", frame: CGRect(x: 100, y: 100, width: 120, height: 30), angle: .degrees(90))]
            var selection: Set<String> = []
            var edits: [NoteEdit<String>] = []

            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let i = items.firstIndex(where: { $0.id == change.id }) { items[i].frame = change.after }
                }
            }
        }

        final class Recorder: Sendable {
            let items = Mutex<[NoteSelectionContext<String>.Item]>([])
            let handles = Mutex<[CGPoint]>([])
        }

        struct BoardView: View {
            @Bindable var board: Board
            let recorder: Recorder
            var body: some View {
                Note(selection: $board.selection) {
                    NoteContents(board.items, frame: \.frame) { _ in Color(red: 1, green: 0, blue: 0) }
                        .rotation(\.angle)
                }
                .noteSelectionDecoration { [recorder] context, selection in
                    recorder.items.withLock { $0 = selection.items }
                    recorder.handles.withLock { $0 = selection.handles }
                    NoteSelectionDecoration.drawStandard(in: &context, selection)
                }
                .onNoteEdit { board.apply($0) }
                .background(Color.white)
            }
        }

        static func makeWindow(_ board: Board, recorder: Recorder) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Base.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = Base.FirstMouseHostingView(rootView: BoardView(board: board, recorder: recorder))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        static func isRed(_ color: (r: CGFloat, g: CGFloat, b: CGFloat)) -> Bool { color.r > 0.8 && color.g < 0.5 && color.b < 0.5 }

        @Test("A rotated content is drawn and hit rotated; its outline, handles and resize follow the rotation", .timeLimit(.minutes(1)))
        func rotated() {
            let board = Board()
            let recorder = Recorder()
            let window = Self.makeWindow(board, recorder: recorder)
            defer { window.close() }
            #expect(Self.isRed(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 160, y: 70))), "inside the rotated bar")
            #expect(!Self.isRed(NoteExtensionPointTests.color(in: window, at: CGPoint(x: 110, y: 115))), "inside the unrotated frame only")

            // A press outside the rotated bar selects nothing; inside it selects the bar.
            Base.mouse(.leftMouseDown, CGPoint(x: 110, y: 115), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 110, y: 115), in: window)
            #expect(board.selection.isEmpty)
            Base.mouse(.leftMouseDown, CGPoint(x: 160, y: 70), in: window)
            Base.mouse(.leftMouseUp, CGPoint(x: 160, y: 70), in: window)
            WindowHostedTests.waitUntil(in: window) { recorder.items.withLock { !$0.isEmpty } }
            #expect(board.selection == ["bar"])

            let item = recorder.items.withLock { $0.first }
            #expect(item.map { abs($0.rotation.degrees - 90) < 1e-9 } == true)
            // Corners of the rotated frame: top-leading (100, 100) turns to (175, 55).
            #expect(item.map { abs($0.corners[0].x - 175) < 0.01 && abs($0.corners[0].y - 55) < 0.01 } == true, "\(String(describing: item?.corners))")
            let handles = recorder.handles.withLock { $0 }
            #expect(handles.contains { abs($0.x - 145) < 0.01 && abs($0.y - 175) < 0.01 }, "the bottom-trailing handle at its rotated place: \(handles)")

            // Drag the rotated bottom-trailing handle 20 pt along the bar's own x axis (down
            // on screen): the bar grows to 140 x 30, its top-leading corner stays at (175, 55).
            Base.drag(from: CGPoint(x: 145, y: 175), to: CGPoint(x: 145, y: 195), in: window)
            guard case .resize(let change) = board.edits.last else {
                Issue.record("expected a resize, got \(board.edits)")
                return
            }
            #expect(abs(change.after.width - 140) < 0.01 && abs(change.after.height - 30) < 0.01)
            let fixed = RotatedFrame(change.after, angle: .pi / 2).toWorld(CGPoint(x: change.after.minX, y: change.after.minY))
            #expect(abs(fixed.x - 175) < 0.01 && abs(fixed.y - 55) < 0.01)
        }
    }
}
#endif
