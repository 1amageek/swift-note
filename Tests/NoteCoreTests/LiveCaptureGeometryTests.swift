#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import NoteCore

extension WindowHostedTests {
    /// The mounted-view capture crops the content's on-screen pixels out of a window
    /// image (L-4). A capturer that renders the real window stands in for ScreenCaptureKit,
    /// so the crop rectangle, the zoom and the poster scale are what production computes.
    @Suite("LiveNode capture geometry (integration)")
    @MainActor
    struct LiveCaptureGeometryTests {

        struct Item: Identifiable, Hashable {
            let id: String
            var frame: CGRect
        }

        @MainActor
        @Observable
        final class Board {
            var items = [Item(id: "live", frame: CGRect(x: 40, y: 40, width: 160, height: 100))]
            var viewport = Viewport()
            /// The live view: left half red and right half blue, or all green.
            var split = true
            var failures: [NoteLiveFailure] = []
        }

        struct BoardView: View {
            @Bindable var board: Board
            var body: some View {
                Note(viewport: $board.viewport) {
                    NoteContents(board.items, frame: \.frame) { _ in
                        LiveNode(mount: .persistent) {
                            if board.split {
                                HStack(spacing: 0) { Color(red: 1, green: 0, blue: 0); Color(red: 0, green: 0, blue: 1) }
                            } else {
                                Color.green
                            }
                        } placeholder: {
                            Color.yellow
                        }
                    }
                }
                .onNoteLiveFailure { _, failure in board.failures.append(failure) }
                .background(Color.white)
            }
        }

        /// Renders the window as ScreenCaptureKit would: the whole frame (title bar
        /// included) at the backing scale, the content view in its place.
        @MainActor
        final class WindowRenderingCapturer: LiveWindowCapturing {
            weak var window: NSWindow?
            var count = 0
            func capture(windowID: CGWindowID) async throws -> CGImage {
                count += 1
                guard let window, let view = window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    throw LiveSnapshotCaptureError.windowUnavailable
                }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let content = rep.cgImage else { throw LiveSnapshotCaptureError.imageUnavailable }
                let scale = window.backingScaleFactor
                let frame = window.frame
                let contentRect = window.contentRect(forFrameRect: frame)
                guard let context = CGContext(
                    data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale), bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { throw LiveSnapshotCaptureError.imageUnavailable }
                context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: frame.width * scale, height: frame.height * scale))
                context.draw(content, in: CGRect(
                    x: (contentRect.minX - frame.minX) * scale, y: (contentRect.minY - frame.minY) * scale,
                    width: contentRect.width * scale, height: contentRect.height * scale
                ))
                guard let image = context.makeImage() else { throw LiveSnapshotCaptureError.imageUnavailable }
                return image
            }
        }

        static let size = CGSize(width: 480, height: 320)

        static func color(in window: NSWindow, at point: CGPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / view.bounds.width
            guard let c = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.deviceRGB) else { return nil }
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }

        static func isRed(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)?) -> Bool { c.map { $0.r > 0.7 && $0.g < 0.4 && $0.b < 0.4 } ?? false }
        static func isBlue(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)?) -> Bool { c.map { $0.b > 0.7 && $0.r < 0.4 && $0.g < 0.6 } ?? false }

        static func settle(_ timeout: Duration, in window: NSWindow, until done: () -> Bool) async {
            let deadline = ContinuousClock.now + timeout
            while !done(), ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }

        /// Captures the split live view at `zoom`, then turns the live view green: what is
        /// drawn afterwards is the poster. Its left part must be red and its right part
        /// blue, near every corner, so the crop was the content's on-screen rectangle.
        func posterMatchesContent(zoom: CGFloat) async {
            let capturer = WindowRenderingCapturer()
            LiveCaptureTesting.capturer = capturer
            defer { LiveCaptureTesting.capturer = nil }
            let board = Board()
            board.viewport = Viewport(offset: .zero, zoom: zoom)
            SurfaceHostingTesting.acceptsFirstMouse = true
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            capturer.window = window
            defer { window.close() }

            await Self.settle(.seconds(3), in: window) { capturer.count > 0 }
            await Self.settle(.milliseconds(500), in: window) { false }
            board.split = false
            await Self.settle(.milliseconds(300), in: window) { false }

            let screen = board.viewport.worldToScreen(board.items[0].frame)
            let inset: CGFloat = 4
            let left = [CGPoint(x: screen.minX + inset, y: screen.minY + inset), CGPoint(x: screen.minX + inset, y: screen.maxY - inset),
                        CGPoint(x: screen.minX + screen.width * 0.25, y: screen.midY)]
            let right = [CGPoint(x: screen.maxX - inset, y: screen.minY + inset), CGPoint(x: screen.maxX - inset, y: screen.maxY - inset),
                         CGPoint(x: screen.minX + screen.width * 0.75, y: screen.midY)]
            for point in left {
                let c = Self.color(in: window, at: point)
                #expect(Self.isRed(c), "zoom \(zoom): poster at \(point) is \(String(describing: c)); failures: \(board.failures)")
            }
            for point in right {
                let c = Self.color(in: window, at: point)
                #expect(Self.isBlue(c), "zoom \(zoom): poster at \(point) is \(String(describing: c)); failures: \(board.failures)")
            }
        }

        @Test("Zooming in past a zoomed-out poster captures a sharper one once the viewport is still (L-7)", .timeLimit(.minutes(1)))
        func zoomInRecaptures() async {
            let capturer = WindowRenderingCapturer()
            LiveCaptureTesting.capturer = capturer
            defer { LiveCaptureTesting.capturer = nil }
            let board = Board()
            board.viewport = Viewport(offset: .zero, zoom: 0.5)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: BoardView(board: board))
            window.orderFrontRegardless()
            capturer.window = window
            defer { window.close() }
            await Self.settle(.seconds(3), in: window) { capturer.count > 0 }
            await Self.settle(.milliseconds(500), in: window) { false }
            #expect(capturer.count == 1, "one zoomed-out capture; failures: \(board.failures)")

            board.viewport = Viewport(offset: .zero, zoom: 1)
            await Self.settle(.seconds(3), in: window) { capturer.count > 1 }
            await Self.settle(.milliseconds(500), in: window) { false }
            #expect(capturer.count == 2, "a sharper capture at zoom 1; failures: \(board.failures)")
            board.split = false
            await Self.settle(.milliseconds(300), in: window) { false }
            let screen = board.viewport.worldToScreen(board.items[0].frame)
            #expect(Self.isRed(Self.color(in: window, at: CGPoint(x: screen.minX + 4, y: screen.midY))), "the poster is drawn, not the live view")
            #expect(Self.isBlue(Self.color(in: window, at: CGPoint(x: screen.maxX - 4, y: screen.midY))))

            // Zooming out again needs no capture: the sharper poster has enough pixels.
            board.viewport = Viewport(offset: .zero, zoom: 0.5)
            await Self.settle(.milliseconds(800), in: window) { false }
            #expect(capturer.count == 2)
        }

        @Test("The mounted-view capture crops the content's on-screen rectangle when zoomed in", .timeLimit(.minutes(1)))
        func zoomedIn() async {
            await posterMatchesContent(zoom: 2)
        }

        @Test("The mounted-view capture at zoom 1", .timeLimit(.minutes(1)))
        func actualSize() async {
            await posterMatchesContent(zoom: 1)
        }

        @Test("The mounted-view capture gives a poster when zoomed out", .timeLimit(.minutes(1)))
        func zoomedOut() async {
            await posterMatchesContent(zoom: 0.5)
        }
    }
}
#endif
