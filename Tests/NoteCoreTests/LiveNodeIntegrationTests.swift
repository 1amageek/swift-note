#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// LiveNode in a real `Note` (Stage 2j). The live view is translucent green; the
    /// poster its provider takes is red or blue; the placeholder is yellow. A Canvas copy
    /// under the live view would show through the green.
    @Suite("LiveNode (integration)")
    @MainActor
    struct LiveNodeIntegrationTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        @MainActor
        @Observable
        final class Board {
            var items = [Item(id: "live", frame: CGRect(x: 40, y: 40, width: 160, height: 100))]
            var editing: String?
            var keep = false
            /// The app's input condition (`liveInput`).
            var input = false
            /// The live view has a 20-point header marked as its drag region.
            var dragRegion = false
            var posterRed: CGFloat = 1
            var posterDelay: Duration = .zero
            var posterPixels = 4
            /// `.persistent` has no poster backdrop under the live view, so a Canvas copy
            /// under the translucent live view would show.
            var mount: NoteLiveMountPolicy = .onInteraction
            /// False: the live view registers no native provider, so posters come from the
            /// mounted-view capture.
            var nativeProvider = true
            var captures = 0
            var mounted = 0
            var failures: [NoteLiveFailure] = []
            var edits: [NoteEdit<String>] = []
            func apply(_ edit: NoteEdit<String>) {
                edits.append(edit)
                for change in edit.changes {
                    if let index = items.firstIndex(where: { $0.id == change.id }) { items[index].frame = change.after }
                }
            }
        }

        /// The live view: translucent green, with a native poster provider.
        struct Probe: View {
            let board: Board
            @Environment(\.noteLivePosterContext) private var poster
            var body: some View {
                ZStack(alignment: .top) {
                    Color.green.opacity(0.5)
                    if board.dragRegion {
                        Color.clear.frame(height: 20).contentShape(Rectangle()).noteDragRegion()
                    }
                }
                    .onAppear {
                        board.mounted += 1
                        let board = board
                        guard board.nativeProvider else { return }
                        poster?.registerPosterProvider {
                            board.captures += 1
                            if board.posterDelay > .zero {
                                do { try await Task.sleep(for: board.posterDelay) } catch { return nil }
                            }
                            // posterPixels 0: a 4 x 4 image, below any content's resolution;
                            // negative: no snapshot.
                            let scale = board.posterPixels
                            guard scale >= 0 else { return nil }
                            guard scale > 0 else { return NoteLiveSnapshot(cgImage: LiveNodeTests.image(4, 4), scale: 1) }
                            return NoteLiveSnapshot(cgImage: LiveNodeTests.image(160 * scale, 100 * scale, red: board.posterRed),
                                                    scale: CGFloat(scale))
                        }
                    }
                    .onDisappear { board.mounted -= 1 }
            }
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { _ in
                        LiveNode(mount: board.mount) {
                            Probe(board: board)
                        } placeholder: {
                            Color.yellow
                        }
                    }
                    .editable { _ in true }
                    .live { [keep = board.keep] _ in keep }
                    .liveInput { [input = board.input] _ in input }
                }
                .onNoteEdit { board.apply($0) }
                .onNoteLiveFailure { _, failure in board.failures.append(failure) }
                .background(Color.white)
            }
        }

        static let size = CGSize(width: 480, height: 320)

        static func makeWindow(_ board: Board) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            return window
        }

        enum Seen: Equatable { case live, red, blue, yellow, mixed, white }

        /// Waits with `Task.sleep`, so main-actor tasks (poster captures, handoffs) run; a
        /// nested run loop inside a synchronous main-actor test would starve them.
        static func settle(_ timeout: Duration = .seconds(1), in window: NSWindow, until done: () -> Bool = { false }) async {
            let deadline = ContinuousClock.now + timeout
            while !done(), ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }

        /// What is drawn at the middle of a content frame.
        static func seen(in window: NSWindow, at point: CGPoint = CGPoint(x: 120, y: 90)) -> Seen {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return .white }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            guard let c = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.deviceRGB) else { return .white }
            let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
            if r > 0.85, g > 0.85, b > 0.85 { return .white }
            if r > 0.85, g > 0.7, b < 0.3 { return .yellow }
            // The live view is green at 50% over white: green clearly above red and blue.
            if g - r > 0.15, g - b > 0.12, r < 0.75 { return r > 0.45 && r < 0.75 ? .live : .mixed }
            if r > 0.7, g < 0.35, b < 0.35 { return .red }
            if b > 0.7, r < 0.35, g < 0.35 { return .blue }
            return .mixed
        }

        static func doubleClick(_ point: CGPoint, in window: NSWindow) {
            NoteConnectorIntegrationTests.doubleClick(point, in: window)
        }

        static func escape(in window: NSWindow) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ) else { preconditionFailure("Could not create a key event") }
            window.sendEvent(event)
        }

        /// Stands in for ScreenCaptureKit: the whole window in one color, at its backing
        /// scale.
        @MainActor
        final class FakeWindowCapturer: LiveWindowCapturing {
            var red: CGFloat = 1
            var count = 0
            weak var window: NSWindow?
            func capture(windowID: CGWindowID) async throws -> CGImage {
                count += 1
                guard let window else { throw LiveSnapshotCaptureError.windowUnavailable }
                let scale = window.backingScaleFactor
                return LiveNodeTests.image(Int(window.frame.width * scale), Int(window.frame.height * scale), red: red)
            }
        }

        @Test("A mounted row leaves with residency and comes back hidden with its poster (L-1a)", .timeLimit(.minutes(1)))
        func rowFollowsResidency() async {
            let board = Board()
            board.mount = .persistent
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            #expect(board.mounted == 1)
            board.items[0].frame.origin = CGPoint(x: 40_000, y: 40)
            await Self.settle(.seconds(1), in: window) { board.mounted == 0 }
            #expect(board.mounted == 0, "the row's own registration must not keep it mounted")
            board.items[0].frame.origin = CGPoint(x: 40, y: 40)
            await Self.settle(.seconds(1), in: window) { board.mounted == 1 && Self.seen(in: window) == .red }
            #expect(board.mounted == 1)
            #expect(Self.seen(in: window) == .red, "the poster was kept")
            #expect(board.captures == 1)
        }

        @Test("A persistent row mounted hidden captures its mounted view when an edit ends (L-3, L-4)", .timeLimit(.minutes(1)))
        func mountedViewHandoff() async {
            let capturer = FakeWindowCapturer()
            LiveCaptureTesting.capturer = capturer
            defer { LiveCaptureTesting.capturer = nil }
            let board = Board()
            board.mount = .persistent
            board.nativeProvider = false
            let window = Self.makeWindow(board)
            capturer.window = window
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { Self.seen(in: window) == .red }
            #expect(Self.seen(in: window) == .red, "the warmup poster comes from the mounted view")
            // Away and back: the row mounts again while hidden.
            board.items[0].frame.origin = CGPoint(x: 40_000, y: 40)
            await Self.settle(.seconds(1), in: window) { board.mounted == 0 }
            board.items[0].frame.origin = CGPoint(x: 40, y: 40)
            await Self.settle(.seconds(1), in: window) { board.mounted == 1 && Self.seen(in: window) == .red }

            capturer.red = 0
            Self.doubleClick(CGPoint(x: 120, y: 90), in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == "live" }
            Self.escape(in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == nil }
            await Self.settle(.seconds(2), in: window) { Self.seen(in: window) == .blue }
            #expect(Self.seen(in: window) == .blue, "the handoff captured the now visible mounted view; failures: \(board.failures)")
        }

        @Test("A poster of another size is not shown again after the size returns (L-6)", .timeLimit(.minutes(1)))
        func posterDroppedOnResize() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            board.posterPixels = 0            // captures at the new size fail
            board.items[0].frame.size = CGSize(width: 200, height: 100)
            await Self.settle(.seconds(2), in: window) { !board.failures.isEmpty }
            board.posterPixels = 4
            board.posterRed = 0
            board.items[0].frame.size = CGSize(width: 160, height: 100)
            await Self.settle(.seconds(2), in: window) { Self.seen(in: window) == .blue }
            #expect(Self.seen(in: window) == .blue, "the red poster was dropped when the size changed")
        }

        @Test("A removed content's poster is not shown when its ID returns (L-6)", .timeLimit(.minutes(1)))
        func posterDroppedOnRemoval() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            let item = board.items[0]
            board.items = []
            await Self.settle(.milliseconds(300), in: window)
            board.posterRed = 0
            board.items = [item]
            await Self.settle(.seconds(2), in: window) { Self.seen(in: window) == .blue }
            #expect(Self.seen(in: window) == .blue, "the poster of the removed content was dropped")
        }

        @Test("Warmup shows the live view, takes the first poster, then the Canvas draws it and the view unmounts (L-2, L-5)", .timeLimit(.minutes(1)))
        func warmup() async {
            let board = Board()
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures > 0 && board.mounted == 0 }
            #expect(board.captures == 1, "captures: \(board.captures), mounted: \(board.mounted), seen: \(Self.seen(in: window))")
            #expect(board.mounted == 0, "an onInteraction live view unmounts once the Canvas owns drawing")
            #expect(Self.seen(in: window) == .red, "the Canvas draws the poster")
        }

        @Test("Editing shows the live view alone; ending it holds the view until a fresh poster, then the Canvas draws it (L-2, L-3)", .timeLimit(.minutes(1)))
        func editHandoff() async {
            let board = Board()
            board.mount = .persistent
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            Self.doubleClick(CGPoint(x: 120, y: 90), in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == "live" }
            await Self.settle(.milliseconds(300), in: window)
            #expect(Self.seen(in: window) == .live, "only the live view draws; no Canvas copy under it")

            board.posterRed = 0
            board.posterDelay = .milliseconds(400)
            Self.escape(in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == nil }
            await Self.settle(.milliseconds(150), in: window)
            #expect(Self.seen(in: window) == .live, "held during the capture: the old red poster never shows")
            await Self.settle(.seconds(2), in: window) { Self.seen(in: window) == .blue }
            #expect(board.captures == 2)
            #expect(Self.seen(in: window) == .blue, "the fresh poster, drawn by the Canvas")
            #expect(board.mounted == 1, "a persistent live view stays mounted, hidden")
        }

        @Test("The app's live condition shows the live view without taking input (L-3)", .timeLimit(.minutes(1)))
        func keptLive() async {
            let board = Board()
            board.mount = .persistent
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            board.keep = true
            await Self.settle(.seconds(1), in: window) { Self.seen(in: window) == .live }
            await Self.settle(.milliseconds(200), in: window)
            #expect(Self.seen(in: window) == .live)
            // A press goes through to the note: the content moves.
            NoteConnectorIntegrationTests.press(CGPoint(x: 120, y: 90), moveTo: CGPoint(x: 140, y: 110), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 140, y: 110), in: window)
            #expect(board.items[0].frame.origin == CGPoint(x: 60, y: 60))
        }

        @Test("The app's input condition: presses reach the live view, not the note; its drag region moves the content; without it the press is the note's (L-2, T-5)", .timeLimit(.minutes(1)))
        func liveInput() async {
            let board = Board()
            board.mount = .persistent
            board.dragRegion = true
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            board.input = true
            await Self.settle(.seconds(1), in: window) { Self.seen(in: window) == .live }
            await Self.settle(.milliseconds(200), in: window)
            #expect(Self.seen(in: window) == .live)
            #expect(board.editing == nil, "taking input is not editing")

            // A drag on the live view is the view's: the note moves nothing.
            NoteConnectorIntegrationTests.press(CGPoint(x: 120, y: 90), moveTo: CGPoint(x: 140, y: 110), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 140, y: 110), in: window)
            await Self.settle(.milliseconds(100), in: window)
            #expect(board.items[0].frame.origin == CGPoint(x: 40, y: 40))
            #expect(board.edits.isEmpty)

            // Its header moves it: one move edit.
            NoteConnectorIntegrationTests.press(CGPoint(x: 120, y: 48), moveTo: CGPoint(x: 150, y: 78), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 150, y: 78), in: window)
            await Self.settle(.seconds(1), in: window) { board.items[0].frame.origin != CGPoint(x: 40, y: 40) }
            #expect(board.items[0].frame.origin == CGPoint(x: 70, y: 70))
            #expect(board.edits.count == 1)

            // Without the condition a press is the note's again.
            board.input = false
            await Self.settle(.seconds(1), in: window) { Self.seen(in: window, at: CGPoint(x: 150, y: 120)) == .red }
            NoteConnectorIntegrationTests.press(CGPoint(x: 150, y: 120), moveTo: CGPoint(x: 170, y: 140), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 170, y: 140), in: window)
            await Self.settle(.seconds(1), in: window) { board.items[0].frame.origin != CGPoint(x: 70, y: 70) }
            #expect(board.items[0].frame.origin == CGPoint(x: 90, y: 90))
        }

        @Test("An interaction-end capture below the resolution is a failure: the overlay holds, the old poster never returns (L-3, L-4)", .timeLimit(.minutes(1)))
        func handoffBelowResolution() async {
            let board = Board()
            board.mount = .persistent
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { board.captures == 1 && Self.seen(in: window) == .red }
            Self.doubleClick(CGPoint(x: 120, y: 90), in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == "live" }
            board.posterPixels = 0
            Self.escape(in: window)
            await Self.settle(.seconds(1), in: window) { board.editing == nil }
            await Self.settle(.seconds(1), in: window) { !board.failures.isEmpty }
            await Self.settle(.milliseconds(200), in: window)
            #expect(board.failures.map(\.stage).contains(.normalization))
            #expect(Self.seen(in: window) == .live, "the poster from before the edit is not shown")
        }

        @Test("A native provider that returns nothing is reported (L-4)", .timeLimit(.minutes(1)))
        func nativeProviderReturnsNothing() async {
            let board = Board()
            board.posterPixels = -1
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { !board.failures.isEmpty }
            #expect(board.failures.first?.stage == .nativeCapture)
            #expect(Self.seen(in: window) == .live)
        }

        @Test("A poster below the content's resolution is reported and not stored (L-4)", .timeLimit(.minutes(1)))
        func failure() async {
            let board = Board()
            board.posterPixels = 0
            let window = Self.makeWindow(board)
            defer { window.close() }
            await Self.settle(.seconds(2), in: window) { !board.failures.isEmpty }
            #expect(board.failures.first?.stage == .normalization)
            #expect(Self.seen(in: window) == .live, "without a poster the live view keeps drawing")
        }
    }
}
#endif
