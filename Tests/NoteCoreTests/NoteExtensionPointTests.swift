#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// World layers, input extensions with claims, and the public hit test (Stage 2k).
    @Suite("Note extension points (integration)")
    @MainActor
    struct NoteExtensionPointTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        /// State a layer reads: changing it must redraw the pass.
        @MainActor
        @Observable
        final class LayerSource {
            var color = Color(red: 1, green: 0, blue: 0)
            /// Not observed: counting must not itself redraw.
            @ObservationIgnored var draws = 0
        }

        @MainActor
        final class Probe: NoteInputExtension {
            var host: NoteInputHost?
            var installs = 0
            var uninstalls = 0
            func install(in host: NoteInputHost) {
                self.host = host
                installs += 1
            }
            func uninstall(from host: NoteInputHost) {
                uninstalls += 1
                self.host = nil
            }
        }

        @MainActor
        @Observable
        final class Board {
            var items = [
                Item(id: "card", frame: CGRect(x: 40, y: 40, width: 120, height: 80)),
                Item(id: "widget", frame: CGRect(x: 240, y: 40, width: 120, height: 80)),
            ]
            var selection: Set<String> = []
            var editing: String?
            var edits: [NoteEdit<String>] = []
            var extensionOn = true
        }

        struct BoardView: View {
            @Bindable var board: Board
            let source: LayerSource
            let probe: Probe
            var body: some View {
                let source = source
                var note = Note(selection: $board.selection, editing: $board.editing) {
                    NoteContents(board.items, frame: \.frame) { _ in
                        Color.gray.opacity(0.6)
                    }
                    .editable { $0.id == "card" }
                    .takesPencil { $0.id == "widget" }
                }
                .onNoteEdit { board.edits.append($0) }
                // Below: a band across the whole window; above: a square over the card.
                .noteLayer(NoteLayer(placement: .belowContents) { _ in
                    let color = source.color
                    source.draws += 1
                    return NoteLayerDrawing { context in
                        context.fill(Path(CGRect(x: 0, y: 150, width: 480, height: 40)), with: .color(color))
                        context.fill(Path(CGRect(x: 60, y: 60, width: 20, height: 20)), with: .color(color))
                    }
                })
                .noteLayer(NoteLayer(placement: .aboveContents) { _ in
                    NoteLayerDrawing { context in
                        context.fill(Path(CGRect(x: 100, y: 60, width: 20, height: 20)), with: .color(Color(red: 0, green: 0, blue: 1)))
                    }
                })
                if board.extensionOn { note = note.noteInputExtension(probe) }
                return note.background(Color.white)
            }
        }

        static let size = CGSize(width: 480, height: 320)

        static func makeWindow(_ board: Board, source: LayerSource, probe: Probe) -> NSWindow {
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NoteTableIntegrationTests.FirstMouseHostingView(rootView: BoardView(board: board, source: source, probe: probe))
            window.orderFrontRegardless()
            WindowHostedTests.waitUntil(timeout: 0.4, in: window) { false }
            return window
        }

        static func color(in window: NSWindow, at point: CGPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return (1, 1, 1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            guard let c = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.deviceRGB) else { return (1, 1, 1) }
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }

        @Test("World layers draw under and over the contents, and redraw when what they read changes (N-LAYER-1)", .timeLimit(.minutes(1)))
        func layers() {
            let board = Board(), source = LayerSource(), probe = Probe()
            let window = Self.makeWindow(board, source: source, probe: probe)
            defer { window.close() }
            let band = Self.color(in: window, at: CGPoint(x: 200, y: 170))
            #expect(band.r > 0.9 && band.g < 0.3, "the below layer is drawn where nothing covers it: \(band)")
            let underCard = Self.color(in: window, at: CGPoint(x: 70, y: 70))
            #expect(underCard.r < 0.85, "the card (gray) covers the below layer: \(underCard)")
            let overCard = Self.color(in: window, at: CGPoint(x: 110, y: 70))
            #expect(overCard.b > 0.9 && overCard.r < 0.3, "the above layer covers the card: \(overCard)")

            let drawsBefore = source.draws
            source.color = Color(red: 0, green: 1, blue: 0)
            WindowHostedTests.waitUntil(in: window) { Self.color(in: window, at: CGPoint(x: 200, y: 170)).g > 0.8 }
            let after = Self.color(in: window, at: CGPoint(x: 200, y: 170))
            #expect(after.g > 0.8 && after.r < 0.7, "the layer redrew from the changed state (green in the display's color space): \(after)")
            #expect(source.draws > drawsBefore)
        }

        @Test("An input extension is installed, claims cancel a drag without an edit and block presses (N-INPUT-1, N-INPUT-2)", .timeLimit(.minutes(1)))
        func claims() {
            let board = Board(), source = LayerSource(), probe = Probe()
            let window = Self.makeWindow(board, source: source, probe: probe)
            defer { window.close() }
            #expect(probe.installs == 1)
            guard let host = probe.host else {
                Issue.record("not installed")
                return
            }
            // A drag in progress is cancelled by a claim: no move edit.
            NoteConnectorIntegrationTests.mouse(.leftMouseDown, CGPoint(x: 100, y: 80), in: window)
            NoteConnectorIntegrationTests.mouse(.leftMouseDragged, CGPoint(x: 130, y: 90), in: window)
            host.claimInput()
            NoteConnectorIntegrationTests.mouse(.leftMouseDragged, CGPoint(x: 160, y: 100), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 160, y: 100), in: window)
            #expect(board.edits.isEmpty, "a claimed surface emits nothing")
            #expect(board.items[0].frame.origin == CGPoint(x: 40, y: 40))
            // While claimed a press starts nothing, not even a selection.
            board.selection = []
            NoteConnectorIntegrationTests.press(CGPoint(x: 300, y: 80), moveTo: CGPoint(x: 330, y: 90), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 330, y: 90), in: window)
            #expect(board.selection.isEmpty)
            #expect(board.edits.isEmpty)
            // Released: a drag moves again.
            host.releaseInput()
            NoteConnectorIntegrationTests.press(CGPoint(x: 100, y: 80), moveTo: CGPoint(x: 120, y: 80), in: window)
            NoteConnectorIntegrationTests.release(CGPoint(x: 120, y: 80), in: window)
            #expect(board.edits.count == 1)
            // Removing the extension uninstalls it and drops its claims.
            host.claimInput()
            board.extensionOn = false
            WindowHostedTests.waitUntil(in: window) { probe.uninstalls == 1 }
            #expect(probe.uninstalls == 1)
            #expect(!host.isClaimed)
        }

        @Test("The hit test names the topmost content and whether it takes Pencil (N-HIT-1)", .timeLimit(.minutes(1)))
        func hitTest() {
            let board = Board(), source = LayerSource(), probe = Probe()
            let window = Self.makeWindow(board, source: source, probe: probe)
            defer { window.close() }
            guard let host = probe.host else {
                Issue.record("not installed")
                return
            }
            #expect(host.content(at: CGPoint(x: 60, y: 60))?.id == AnyHashable("card"))
            #expect(host.content(at: CGPoint(x: 60, y: 60))?.takesPencil == false)
            #expect(host.content(at: CGPoint(x: 260, y: 60))?.takesPencil == true)
            #expect(host.content(at: CGPoint(x: 200, y: 250)) == nil)
            board.editing = "card"
            WindowHostedTests.waitUntil(in: window) { false }
            #expect(host.content(at: CGPoint(x: 60, y: 60))?.takesPencil == true, "the edited content takes Pencil")
            #expect(host.viewport == Viewport())
        }

        @Test("The hit test reads the contents as they are now, after the app's data changes: reordered, grown and shrunk (N-HIT-1)", .timeLimit(.minutes(1)))
        func hitTestFollowsData() {
            let board = Board(), source = LayerSource(), probe = Probe()
            let window = Self.makeWindow(board, source: source, probe: probe)
            defer { window.close() }
            guard let host = probe.host else {
                Issue.record("not installed")
                return
            }
            // Reordered: each content's predicate is its own, not that of the element that
            // stood at its offset before.
            board.items.reverse()
            WindowHostedTests.waitUntil(in: window) { false }
            #expect(host.content(at: CGPoint(x: 60, y: 60))?.id == AnyHashable("card"))
            #expect(host.content(at: CGPoint(x: 60, y: 60))?.takesPencil == false)
            #expect(host.content(at: CGPoint(x: 260, y: 60))?.takesPencil == true)
            // Grown: a content past the first data's end is read, not out of range.
            board.items.append(Item(id: "later", frame: CGRect(x: 40, y: 200, width: 120, height: 80)))
            WindowHostedTests.waitUntil(in: window) { false }
            #expect(host.content(at: CGPoint(x: 60, y: 220))?.id == AnyHashable("later"))
            #expect(host.content(at: CGPoint(x: 60, y: 220))?.takesPencil == false)
            // Shrunk back to one.
            board.items = [Item(id: "widget", frame: CGRect(x: 40, y: 40, width: 120, height: 80))]
            WindowHostedTests.waitUntil(in: window) { false }
            #expect(host.content(at: CGPoint(x: 60, y: 60))?.takesPencil == true)
            #expect(host.content(at: CGPoint(x: 60, y: 220)) == nil)
        }
    }
}
#endif
